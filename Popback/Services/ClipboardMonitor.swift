// Polls the macOS pasteboard, waits briefly for multi-step writers to settle, and coalesces adjacent duplicates.
import AppKit
import SwiftData

/// Snapshot of the application that owned focus when a pasteboard change began.
struct ClipboardSourceApp: Sendable, Equatable {
    /// Localized display name of the copying application, when available.
    let localizedName: String?
    /// Bundle identifier of the copying application, when available.
    let bundleIdentifier: String?

    /// Captures attribution metadata from a live running application.
    /// - Parameter application: Frontmost application reported by `NSWorkspace`.
    init(_ application: NSRunningApplication) {
        self.localizedName = application.localizedName
        self.bundleIdentifier = application.bundleIdentifier
    }

    /// Creates explicit source metadata for deterministic tests or unbundled processes.
    /// - Parameters:
    ///   - localizedName: Display name of the source application.
    ///   - bundleIdentifier: Bundle identifier of the source application.
    init(localizedName: String?, bundleIdentifier: String?) {
        self.localizedName = localizedName
        self.bundleIdentifier = bundleIdentifier
    }
}

@MainActor
@Observable
final class ClipboardMonitor {
    private var timer: Timer?
    /// Removes expired clips while no copies happen, since time-based retention
    /// can expire clips without anything new arriving.
    private var cleanupTimer: Timer?
    private var lastChangeCount: Int = 0
    /// Generation currently waiting for multi-step pasteboard writes to finish.
    private var pendingChangeCount: Int?
    /// Delayed task reading the pasteboard once `pendingChangeCount` stabilizes.
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    private let classifier = ContentTypeClassifier()
    private var modelContext: ModelContext?
    private var excludedBundleIds: Set<String> = []

    /// Monitored pasteboard; `.general` in production and an isolated named board in unit tests.
    @ObservationIgnored private let pasteboard: NSPasteboard
    /// Preferences store supplying history limits and privacy toggles.
    @ObservationIgnored private let defaults: UserDefaults
    /// Brief settle window after `changeCount` increments so multi-step writers publish all representations.
    @ObservationIgnored private let settleDelay: Duration
    /// Suppresses audio feedback in automated tests while preserving copy sounds in the app.
    @ObservationIgnored private let playsCopySound: Bool
    /// Supplies the frontmost application at the moment a pasteboard change is detected.
    @ObservationIgnored private let sourceAppProvider: @MainActor () -> ClipboardSourceApp?

    /// How often to check the clipboard. macOS sends no notice when another app
    /// copies, so polling is the only way; a check reads one integer, so a short
    /// interval costs next to nothing and keeps copies from feeling late.
    nonisolated static let pollInterval: TimeInterval = 0.1
    /// Default settle delay letting apps finish `clearContents()` + representation writes before reading.
    nonisolated static let defaultSettleDelay: Duration = .milliseconds(40)
    /// How often expired clips are swept while the app is idle.
    nonisolated static let cleanupInterval: TimeInterval = 60 * 60
    /// Maximum number of recent clips shown in the menu bar menu.
    nonisolated static let recentMenuLimit = 5
    /// UserDefaults key for the History Limit (number of unpinned clips, 0 = unlimited).
    nonisolated static let historyLimitDefaultsKey = "historyLimit"
    /// History Limit used when nothing is stored.
    nonisolated static let defaultHistoryLimit = 500

    var isMonitoring: Bool = false
    /// Called with every copy Popback records, including one that matched the
    /// newest clip in history. The Clip Queue collects from here.
    @ObservationIgnored var onCapture: ((ClipboardItem) -> Void)?
    var latestItems: [ClipboardItem] = []
    var historyLimit: Int {
        get { defaults.object(forKey: Self.historyLimitDefaultsKey) as? Int ?? Self.defaultHistoryLimit }
        set { defaults.set(newValue, forKey: Self.historyLimitDefaultsKey) }
    }

    /// Creates a clipboard monitor bound to the given pasteboard and environment dependencies.
    /// - Parameters:
    ///   - pasteboard: Pasteboard to observe; defaults to `NSPasteboard.general`.
    ///   - defaults: Preferences store for privacy and retention rules.
    ///   - settleDelay: Stabilization delay after `changeCount` changes before reading representations.
    ///   - playsCopySound: Whether new captures play user audio feedback.
    ///   - sourceAppProvider: Closure returning the active source app when a copy occurs.
    init(
        pasteboard: NSPasteboard = .general,
        defaults: UserDefaults = .standard,
        settleDelay: Duration = ClipboardMonitor.defaultSettleDelay,
        playsCopySound: Bool = true,
        sourceAppProvider: @escaping @MainActor () -> ClipboardSourceApp? = {
            NSWorkspace.shared.frontmostApplication.map(ClipboardSourceApp.init)
        }
    ) {
        self.pasteboard = pasteboard
        self.defaults = defaults
        self.settleDelay = settleDelay
        self.playsCopySound = playsCopySound
        self.sourceAppProvider = sourceAppProvider
    }

    /// Starts periodic clipboard polling and retention sweeps against `modelContext`.
    /// - Parameter modelContext: SwiftData context storing captured `ClipboardItem` records.
    func start(modelContext: ModelContext) {
        bind(modelContext: modelContext)
        isMonitoring = true

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.poll()
            }
        }
        // Let the system batch wakeups a little; the delay stays well under what a person notices.
        timer?.tolerance = Self.pollInterval / 5

        // Drop clips that expired while the app was not running, then keep sweeping hourly.
        cleanupOldItems()
        cleanupTimer?.invalidate()
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: Self.cleanupInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.cleanupOldItems()
            }
        }
        cleanupTimer?.tolerance = Self.cleanupInterval / 10
    }

    /// Attaches `modelContext` and baseline `changeCount` without scheduling background timers (used by `start` and unit tests).
    /// - Parameter modelContext: SwiftData context storing captured `ClipboardItem` records.
    func bind(modelContext: ModelContext) {
        cancelPendingCapture()
        self.modelContext = modelContext
        lastChangeCount = pasteboard.changeCount
        loadExcludedApps()
    }

    func stop() {
        cancelPendingCapture()
        timer?.invalidate()
        timer = nil
        cleanupTimer?.invalidate()
        cleanupTimer = nil
        isMonitoring = false
    }

    func toggle() {
        if isMonitoring { stop() } else if let ctx = modelContext { start(modelContext: ctx) }
    }

    func refreshLatestItems() {
        guard let modelContext else { return }
        let descriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\.copiedAt, order: .reverse)]
        )
        var limited = descriptor
        limited.fetchLimit = Self.recentMenuLimit
        latestItems = (try? modelContext.fetch(limited)) ?? []
    }

    /// The newest clip in history, the first one the history list shows.
    func newestItem() -> ClipboardItem? {
        guard let modelContext else { return nil }
        /// Newest first, just the one.
        var descriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\.copiedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    /// Checks `pasteboard.changeCount` and schedules or runs a settled capture when new content arrives.
    func poll() {
        /// Latest generation counter reported by the pasteboard server.
        let currentCount = pasteboard.changeCount

        guard currentCount != lastChangeCount else { return }

        // Our own write (a paste, or the Clip Queue lining up its next item) is tagged synchronously
        // on `@MainActor`, so advance past it immediately without waiting for the settle window.
        if OwnPasteboardWrite.isOwn(pasteboard) {
            cancelPendingCapture()
            lastChangeCount = currentCount
            return
        }

        // Already waiting for this exact pasteboard generation to finish writing representations.
        guard pendingChangeCount != currentCount else { return }

        pendingChangeCount = currentCount
        /// Snapshot of the frontmost app at detection time so a quick ⌘Tab during settle preserves attribution.
        let capturedSource = sourceAppProvider()
        settleTask?.cancel()

        if settleDelay <= .zero {
            completeCapture(expectedChangeCount: currentCount, sourceApp: capturedSource)
            return
        }

        settleTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.settleDelay)
            guard !Task.isCancelled else { return }
            self.completeCapture(expectedChangeCount: currentCount, sourceApp: capturedSource)
        }
    }

    /// Reads and persists the pasteboard once its `changeCount` has remained stable across `settleDelay`.
    /// - Parameters:
    ///   - expectedChangeCount: Pasteboard generation observed when the settle window started.
    ///   - sourceApp: Application that owned focus when the change was detected.
    private func completeCapture(expectedChangeCount: Int, sourceApp: ClipboardSourceApp?) {
        // Another write landed during the settle window; restart stabilization for the newer generation.
        guard pasteboard.changeCount == expectedChangeCount else {
            poll()
            return
        }

        pendingChangeCount = nil
        settleTask = nil
        lastChangeCount = expectedChangeCount

        if OwnPasteboardWrite.isOwn(pasteboard) {
            return
        }

        if let bundleId = sourceApp?.bundleIdentifier,
           excludedBundleIds.contains(bundleId) {
            return
        }

        guard let content = classifier.classify(
            pasteboard,
            defaults: defaults,
            sourceBundleID: sourceApp?.bundleIdentifier
        ) else {
            return
        }

        /// Semantic digest immune to transient RTF/HTML wrapper churn.
        let hash = ClipFingerprint.compute(
            contentType: content.contentType,
            rawData: content.rawData,
            textContent: content.textContent
        )

        // Adjacent deduplication: coalesce only when the newest history record matches this copy.
        if let adjacent = mergeIntoAdjacentDuplicateIfMatched(
            content: content,
            hash: hash,
            sourceApp: sourceApp
        ) {
            onCapture?(adjacent)
            return
        }

        /// Fresh history item when the newest record differs in content, type, or source app.
        let item = ClipboardItem(
            contentType: content.contentType,
            rawData: content.rawData,
            textContent: content.textContent,
            sourceAppName: sourceApp?.localizedName,
            sourceAppBundleId: sourceApp?.bundleIdentifier,
            contentHash: hash
        )

        // Generate thumbnail for images
        if content.contentType == .image {
            item.thumbnailData = generateThumbnail(from: content.rawData)
        }

        modelContext?.insert(item)
        try? modelContext?.save()
        if let url = content.thumbnailFileURL {
            // A bounded preview can be saved without delaying the monitor's next copy.
            Task { await FileImageThumbnail.storeIfNeeded(for: item, from: url) }
        }
        cleanupOldItems()
        refreshLatestItems()
        if playsCopySound {
            SoundFeedback.playCopy()
        }
        onCapture?(item)
    }

    /// Cancels any in-flight settle timer without advancing `lastChangeCount`.
    private func cancelPendingCapture() {
        settleTask?.cancel()
        settleTask = nil
        pendingChangeCount = nil
    }

    /// Updates the newest history item in place when a consecutive copy carries the same semantic content
    /// from the same source application, preventing adjacent duplicate cards regardless of elapsed time.
    /// - Parameters:
    ///   - content: Classified pasteboard payload from the current copy.
    ///   - hash: Normalized fingerprint of `content`.
    ///   - sourceApp: Application that produced the current copy.
    /// - Returns: The updated newest `ClipboardItem` when coalesced, or `nil` when a new item should be inserted.
    private func mergeIntoAdjacentDuplicateIfMatched(
        content: ContentTypeClassifier.ClassifiedContent,
        hash: String,
        sourceApp: ClipboardSourceApp?
    ) -> ClipboardItem? {
        guard let latest = newestItem(),
              latest.contentType == content.contentType,
              Self.hasSameSource(latest, as: sourceApp),
              latest.contentHash == hash else {
            return nil
        }

        /// Whether the raw representation bytes changed (e.g. RTF wrapper refresh) and need updating.
        let rawPayloadChanged = latest.rawData != content.rawData
        latest.copiedAt = Date()
        latest.rawData = content.rawData
        latest.textContent = content.textContent
        latest.contentHash = hash
        if (latest.sourceAppName ?? "").isEmpty, let localizedName = sourceApp?.localizedName {
            latest.sourceAppName = localizedName
        }
        if content.contentType == .image && rawPayloadChanged {
            latest.thumbnailData = generateThumbnail(from: content.rawData)
        }

        try? modelContext?.save()
        if let url = content.thumbnailFileURL, latest.thumbnailData == nil {
            Task { await FileImageThumbnail.storeIfNeeded(for: latest, from: url) }
        }
        refreshLatestItems()
        return latest
    }

    /// Compares source attribution so an identical copy from a different application still appears
    /// under that application's source filter.
    /// - Parameters:
    ///   - item: Existing history item being compared.
    ///   - source: Attribution metadata of the incoming copy.
    /// - Returns: `true` when both copies originated from the same app identity.
    private static func hasSameSource(_ item: ClipboardItem, as source: ClipboardSourceApp?) -> Bool {
        /// Non-empty bundle ID stored on the existing item, if any.
        let itemBundle = (item.sourceAppBundleId?.isEmpty == false) ? item.sourceAppBundleId : nil
        /// Non-empty bundle ID captured for the new copy, if any.
        let sourceBundle = (source?.bundleIdentifier?.isEmpty == false) ? source?.bundleIdentifier : nil

        if let itemBundle, let sourceBundle {
            return itemBundle == sourceBundle
        }
        if itemBundle == nil && sourceBundle == nil {
            return item.sourceAppName == source?.localizedName
        }
        return false
    }

    /// Applies the History Limit and Keep History For settings now, for example
    /// right after either one changes in Settings.
    func applyHistoryRules() {
        cleanupOldItems()
        refreshLatestItems()
    }

    /// Applies both limits while keeping pinned clips and all pinboard members.
    private func cleanupOldItems() {
        guard let modelContext else { return }
        try? HistoryRetention.current.prune(in: modelContext, limit: historyLimit)
    }

    private func generateThumbnail(from data: Data) -> Data? {
        guard let image = NSImage(data: data) else { return nil }
        let maxSize: CGFloat = 320
        let size = image.size
        let scale = min(maxSize / size.width, maxSize / size.height, 1.0)
        let newSize = NSSize(width: size.width * scale, height: size.height * scale)

        let thumbnail = NSImage(size: newSize)
        thumbnail.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: newSize))
        thumbnail.unlockFocus()

        guard let tiffData = thumbnail.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        return pngData
    }

    func loadExcludedApps() {
        guard let modelContext else { return }
        let descriptor = FetchDescriptor<ExcludedApp>()
        let apps = (try? modelContext.fetch(descriptor)) ?? []
        excludedBundleIds = Set(apps.map(\.bundleId))
    }
}
