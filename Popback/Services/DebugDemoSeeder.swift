// Modified for Popback on 2026-11-30. SPDX-License-Identifier: GPL-3.0-only
#if DEBUG
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// Seeds and manages deterministic English demo clipboard history and pinboards in Debug builds.
@MainActor
enum DebugDemoSeeder {

    /// Launch arguments recognized by `PopbackDev` for automated demo seeding and screenshot capture.
    enum LaunchArgument {
        /// Ensures demo items and pinboards exist without deleting existing dev clips.
        nonisolated static let seedDemo = "--seed-demo"
        /// Clears clipboard history and pinboards, then inserts a fresh demo set.
        nonisolated static let resetDemo = "--reset-demo"
        /// Renders README and onboarding screenshots from demo data into the following directory argument.
        nonisolated static let renderScreenshots = "--render-screenshots"
        /// Renders an animated MP4 + GIF product walkthrough video into the following directory argument.
        nonisolated static let renderDemoVideo = "--render-demo-video"
        /// Selects the demo video locale (`en` or `zh-CN`).
        nonisolated static let demoLocale = "--demo-locale"
        /// Hides bottom scene caption pills in the rendered demo video.
        nonisolated static let noDemoCaptions = "--no-captions"
    }

    /// Parsed CLI configuration for headless demo video rendering.
    struct DemoVideoOptions: Equatable, Sendable {
        /// Destination folder for `popback-demo.mp4` and `popback-demo.gif`.
        let outputDirectory: URL
        /// Language identifier (`"en"` or `"zh-Hans"`).
        let localeIdentifier: String
        /// Whether bottom scene caption pills are overlaid.
        let showsCaptions: Bool
    }

    /// Deterministic easing and interpolation functions driving headless demo video animations.
    enum VideoTimelineMath {
        /// Clamps and normalizes `time` within `[start, end]` into `0...1`.
        /// - Parameters:
        ///   - time: Current timeline timestamp in seconds.
        ///   - start: Segment start time.
        ///   - end: Segment end time.
        /// - Returns: Normalized progress in `0...1`.
        nonisolated static func normalizedProgress(at time: Double, from start: Double, to end: Double) -> Double {
            guard end > start else { return time >= end ? 1 : 0 }
            return min(max((time - start) / (end - start), 0), 1)
        }

        /// Cubic ease-out curve (`1 - (1 - t)^3`) for crisp decelerations.
        /// - Parameter t: Normalized progress in `0...1`.
        nonisolated static func easeOutCubic(_ t: Double) -> Double {
            /// Input clamped to the unit interval.
            let clamped = min(max(t, 0), 1)
            /// Remaining distance to `1`.
            let inv = 1 - clamped
            return 1 - inv * inv * inv
        }

        /// Quartic ease-in-out curve for smooth camera zoom/pan and scroll motion.
        /// - Parameter t: Normalized progress in `0...1`.
        nonisolated static func easeInOutQuart(_ t: Double) -> Double {
            /// Input clamped to the unit interval.
            let clamped = min(max(t, 0), 1)
            if clamped < 0.5 {
                return 8 * clamped * clamped * clamped * clamped
            }
            /// Mirrored second-half factor.
            let inv = -2 * clamped + 2
            return 1 - (inv * inv * inv * inv) / 2
        }

        /// Critically-damped spring approximation with subtle overshoot for panel slide-in and popovers.
        /// - Parameter t: Normalized progress in `0...1`.
        nonisolated static func springPop(_ t: Double) -> Double {
            /// Input clamped to the unit interval.
            let clamped = min(max(t, 0), 1)
            guard clamped > 0, clamped < 1 else { return clamped }
            return 1 - exp(-6.2 * clamped) * cos(3.8 * clamped)
        }
    }

    /// Startup seeding behavior derived from process launch arguments.
    enum LaunchMode: Equatable, Sendable {
        /// Idempotently insert missing demo records while keeping existing history.
        case seed
        /// Wipe existing history and pinboards first, then insert the demo set.
        case resetAndSeed
    }

    /// Summary returned after inserting or skipping demo records.
    struct SeedResult: Equatable, Sendable {
        /// Number of new demo `ClipboardItem` records inserted.
        let insertedItems: Int
        /// Number of demo `ClipboardItem` records already present and left untouched.
        let skippedItems: Int
        /// Number of new demo `Pinboard` records inserted.
        let insertedBoards: Int
        /// Number of new `PinboardEntry` links inserted.
        let insertedEntries: Int
    }

    /// Summary returned after removing only demo-owned records from a store.
    struct RemoveResult: Equatable, Sendable {
        /// Number of demo `ClipboardItem` records deleted.
        let removedItems: Int
        /// Number of demo `Pinboard` records deleted.
        let removedBoards: Int
        /// Number of `PinboardEntry` links deleted because their item or board was demo-owned.
        let removedEntries: Int
    }

    /// Stable UUIDs identifying demo clips, pinboards, and entries so seeding is idempotent and reversible.
    enum DemoID {
        /// English release checklist note featured first in history, Clip Queue, and Quick Look.
        nonisolated static let releaseChecklist = UUID(uuidString: "D0000000-0001-4000-8000-000000000001")!
        /// Deep teal color swatch pairing cleanly with the warm terracotta UI accent.
        nonisolated static let tealColor = UUID(uuidString: "D0000000-0001-4000-8000-000000000002")!
        /// Generated PNG graphic with transparent corners and brand accent gradient.
        nonisolated static let brandCardImage = UUID(uuidString: "D0000000-0001-4000-8000-000000000003")!
        /// Apple Human Interface Guidelines design link.
        nonisolated static let designDocsURL = UUID(uuidString: "D0000000-0001-4000-8000-000000000004")!
        /// Multi-file Finder selection group.
        nonisolated static let fileGroup = UUID(uuidString: "D0000000-0001-4000-8000-000000000005")!
        /// Swift 6 code snippet clip that triggers monospaced code rendering.
        nonisolated static let swiftSnippet = UUID(uuidString: "D0000000-0001-4000-8000-000000000006")!
        /// Rich text (RTF) formatted note clip.
        nonisolated static let richTextRelease = UUID(uuidString: "D0000000-0001-4000-8000-000000000007")!
        /// HTML markup snippet clip.
        nonisolated static let htmlSnippet = UUID(uuidString: "D0000000-0001-4000-8000-000000000008")!
        /// Single file reference copied from Finder.
        nonisolated static let singleFile = UUID(uuidString: "D0000000-0001-4000-8000-000000000009")!
        /// Long terminal log exceeding the card body truncation threshold.
        nonisolated static let longLogText = UUID(uuidString: "D0000000-0001-4000-8000-00000000000A")!
        /// Secondary warm terracotta color swatch with a custom title.
        nonisolated static let terracottaColor = UUID(uuidString: "D0000000-0001-4000-8000-00000000000B")!
        /// Swift documentation link from an earlier day for relative-time and source-filter checks.
        nonisolated static let swiftDocsURL = UUID(uuidString: "D0000000-0001-4000-8000-00000000000C")!

        /// Demo pinboard collecting reusable notes, code, colors, and links.
        nonisolated static let snippetsBoard = UUID(uuidString: "D0000000-0002-4000-8000-000000000001")!
        /// Demo pinboard collecting visual assets, swatches, and rich text.
        nonisolated static let designBoard = UUID(uuidString: "D0000000-0002-4000-8000-000000000002")!

        /// Fixed entry IDs for `snippetsBoard`.
        nonisolated static let snippetsEntryIDs: [UUID] = [
            UUID(uuidString: "D0000000-0003-4000-8000-000000000001")!,
            UUID(uuidString: "D0000000-0003-4000-8000-000000000002")!,
            UUID(uuidString: "D0000000-0003-4000-8000-000000000003")!,
            UUID(uuidString: "D0000000-0003-4000-8000-000000000004")!,
        ]

        /// Fixed entry IDs for `designBoard`.
        nonisolated static let designEntryIDs: [UUID] = [
            UUID(uuidString: "D0000000-0003-4000-8000-000000000011")!,
            UUID(uuidString: "D0000000-0003-4000-8000-000000000012")!,
            UUID(uuidString: "D0000000-0003-4000-8000-000000000013")!,
            UUID(uuidString: "D0000000-0003-4000-8000-000000000014")!,
        ]

        /// Ordered top four demo clips showcased in the History panel and Clip Queue screenshots.
        nonisolated static let showcaseClipIDs: [UUID] = [
            releaseChecklist,
            tealColor,
            brandCardImage,
            designDocsURL,
        ]

        /// Primary clip showcased in the onboarding Quick Look screenshot.
        nonisolated static let quickLookClipID = releaseChecklist

        /// Complete set of demo clip identifiers.
        nonisolated static let allClipIDs: Set<UUID> = [
            releaseChecklist,
            tealColor,
            brandCardImage,
            designDocsURL,
            fileGroup,
            swiftSnippet,
            richTextRelease,
            htmlSnippet,
            singleFile,
            longLogText,
            terracottaColor,
            swiftDocsURL,
        ]

        /// Complete set of demo pinboard identifiers.
        nonisolated static let allBoardIDs: Set<UUID> = [
            snippetsBoard,
            designBoard,
        ]
    }

    /// Known macOS apps referenced by demo clips so source icons and source filters render realistically.
    private enum SourceApp {
        /// Source app display name and bundle identifier pair.
        struct Descriptor {
            /// English display name stored on `ClipboardItem.sourceAppName`.
            let name: String
            /// Bundle identifier stored on `ClipboardItem.sourceAppBundleId`.
            let bundleId: String
        }

        /// Apple Notes.
        static let notes = Descriptor(name: "Notes", bundleId: "com.apple.Notes")
        /// Xcode IDE.
        static let xcode = Descriptor(name: "Xcode", bundleId: "com.apple.dt.Xcode")
        /// Safari web browser.
        static let safari = Descriptor(name: "Safari", bundleId: "com.apple.Safari")
        /// Preview image viewer.
        static let preview = Descriptor(name: "Preview", bundleId: "com.apple.Preview")
        /// Digital Color Meter utility.
        static let colorMeter = Descriptor(name: "Digital Color Meter", bundleId: "com.apple.DigitalColorMeter")
        /// TextEdit rich text editor.
        static let textEdit = Descriptor(name: "TextEdit", bundleId: "com.apple.TextEdit")
        /// Finder using Popback's shared bundle ID constant.
        static let finder = Descriptor(name: "Finder", bundleId: FileClip.finderBundleID)
        /// macOS Terminal.
        static let terminal = Descriptor(name: "Terminal", bundleId: "com.apple.Terminal")
    }

    /// Pixel geometry and color tokens used when generating the sample PNG image and color swatches.
    private enum VisualSpec {
        /// Full-resolution sample image width in pixels.
        static let fullWidth = 640
        /// Full-resolution sample image height in pixels.
        static let fullHeight = 400
        /// Thumbnail width matching `ClipboardMonitor`'s 320px thumbnail budget.
        static let thumbnailWidth = 320
        /// Thumbnail height preserving the 16:10 aspect ratio.
        static let thumbnailHeight = 200
        /// Deep teal hex used for the primary showcased color swatch.
        static let tealHex = "#168485"
        /// Warm terracotta hex used for the secondary color swatch.
        static let terracottaHex = "#D96B43"
    }

    /// Blueprint describing one deterministic demo `ClipboardItem`.
    private struct ClipBlueprint {
        /// Fixed record ID used for idempotent inserts and targeted cleanup.
        let id: UUID
        /// Classified clipboard type rendered by Popback.
        let contentType: ContentType
        /// Raw payload stored in `ClipboardItem.rawData`.
        let rawData: Data
        /// Optional searchable text summary stored in `ClipboardItem.textContent`.
        let textContent: String?
        /// Optional pre-rendered PNG thumbnail stored in `ClipboardItem.thumbnailData`.
        let thumbnailData: Data?
        /// Simulated source application metadata.
        let source: SourceApp.Descriptor
        /// Seconds before `now` used to space timestamps naturally across history.
        let ageSeconds: TimeInterval
        /// Optional custom card title shown in the card header.
        let userTitle: String?
    }

    /// Blueprint describing one deterministic demo `Pinboard` and its ordered member clips.
    private struct BoardBlueprint {
        /// Fixed pinboard ID.
        let id: UUID
        /// Pinboard tab title.
        let name: String
        /// Curated dot color assigned to the demo pinboard.
        let color: PinboardColor
        /// Ordered `(entryID, clipID)` pairs pinned to this board.
        let members: [(entryID: UUID, clipID: UUID)]
    }

    // MARK: - Launch Arguments

    /// Parses process arguments to decide whether PopbackDev should seed demo data at launch.
    /// - Parameter arguments: Command-line arguments list; defaults to `ProcessInfo.processInfo.arguments`.
    /// - Returns: `.resetAndSeed` if `--reset-demo` is present, `.seed` if `--seed-demo` is present, otherwise `nil`.
    nonisolated static func launchMode(arguments: [String] = ProcessInfo.processInfo.arguments) -> LaunchMode? {
        // Prefer reset when both flags are passed simultaneously.
        if arguments.contains(LaunchArgument.resetDemo) {
            return .resetAndSeed
        }
        if arguments.contains(LaunchArgument.seedDemo) {
            return .seed
        }
        return nil
    }

    /// Extracts the screenshot output directory when `--render-screenshots <dir>` is passed at launch.
    /// - Parameter arguments: Command-line arguments list; defaults to `ProcessInfo.processInfo.arguments`.
    /// - Returns: Destination directory URL if requested, otherwise `nil`.
    nonisolated static func screenshotOutputDirectory(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> URL? {
        guard let flagIndex = arguments.firstIndex(of: LaunchArgument.renderScreenshots),
              arguments.indices.contains(flagIndex + 1) else {
            return nil
        }
        /// Path argument immediately following `--render-screenshots`.
        let rawPath = arguments[flagIndex + 1]
        guard !rawPath.isEmpty else { return nil }
        return URL(fileURLWithPath: rawPath, isDirectory: true)
    }

    /// Extracts headless demo video rendering options when `--render-demo-video <dir>` is passed at launch.
    /// - Parameter arguments: Command-line arguments list; defaults to `ProcessInfo.processInfo.arguments`.
    /// - Returns: Parsed `DemoVideoOptions` if requested, otherwise `nil`.
    nonisolated static func demoVideoOptions(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> DemoVideoOptions? {
        guard let flagIndex = arguments.firstIndex(of: LaunchArgument.renderDemoVideo),
              arguments.indices.contains(flagIndex + 1) else {
            return nil
        }
        /// Raw output directory path immediately following `--render-demo-video`.
        let rawPath = arguments[flagIndex + 1]
        guard !rawPath.isEmpty, !rawPath.hasPrefix("--") else { return nil }

        /// Normalized locale identifier (`"en"` by default, `"zh-Hans"` for Chinese variants).
        var resolvedLocale = "en"
        if let localeFlagIndex = arguments.firstIndex(of: LaunchArgument.demoLocale),
           arguments.indices.contains(localeFlagIndex + 1) {
            /// Raw locale token supplied on the command line.
            let rawLocale = arguments[localeFlagIndex + 1].lowercased()
            if rawLocale.hasPrefix("zh") {
                resolvedLocale = "zh-Hans"
            }
        } else if let inlineArg = arguments.first(where: { $0.hasPrefix("\(LaunchArgument.demoLocale)=") }) {
            /// Value portion of `--demo-locale=<value>`.
            let rawLocale = String(inlineArg.dropFirst(LaunchArgument.demoLocale.count + 1)).lowercased()
            if rawLocale.hasPrefix("zh") {
                resolvedLocale = "zh-Hans"
            }
        }

        /// Caption visibility flag (`true` unless `--no-captions` is passed).
        let showsCaptions = !arguments.contains(LaunchArgument.noDemoCaptions)
        return DemoVideoOptions(
            outputDirectory: URL(fileURLWithPath: rawPath, isDirectory: true),
            localeIdentifier: resolvedLocale,
            showsCaptions: showsCaptions
        )
    }

    // MARK: - Seeding & Cleanup

    /// Idempotently inserts all missing demo clips, pinboards, and memberships into the SwiftData store.
    /// - Parameters:
    ///   - context: Target `ModelContext` for the debug library.
    ///   - now: Reference timestamp used to offset demo `copiedAt` dates.
    /// - Returns: Counts of inserted and skipped demo records.
    @discardableResult
    static func seed(into context: ModelContext, now: Date = Date()) throws -> SeedResult {
        // Save unrelated pending edits first so rollback only reverts this seed transaction.
        if context.hasChanges {
            try context.save()
        }

        do {
            /// Existing clips indexed by ID for O(1) idempotency checks.
            let existingItems = try context.fetch(FetchDescriptor<ClipboardItem>())
            var itemsByID = Dictionary(uniqueKeysWithValues: existingItems.map { ($0.id, $0) })

            /// Complete deterministic set of demo clip payloads.
            let clipBlueprints = makeClipBlueprints()
            var insertedItems = 0
            var skippedItems = 0

            for blueprint in clipBlueprints {
                if itemsByID[blueprint.id] != nil {
                    skippedItems += 1
                    continue
                }
                /// Semantic SHA-256 content hash matching `ClipboardMonitor`'s normalized digest format.
                let hash = ClipFingerprint.compute(
                    contentType: blueprint.contentType,
                    rawData: blueprint.rawData,
                    textContent: blueprint.textContent
                )
                /// Newly constructed demo clipboard record.
                let item = ClipboardItem(
                    contentType: blueprint.contentType,
                    rawData: blueprint.rawData,
                    textContent: blueprint.textContent,
                    thumbnailData: blueprint.thumbnailData,
                    sourceAppName: blueprint.source.name,
                    sourceAppBundleId: blueprint.source.bundleId,
                    contentHash: hash
                )
                item.id = blueprint.id
                item.copiedAt = now.addingTimeInterval(-blueprint.ageSeconds)
                item.userTitle = blueprint.userTitle
                context.insert(item)
                itemsByID[blueprint.id] = item
                insertedItems += 1
            }

            /// Existing pinboards indexed by ID and inspected for the next available display order.
            let existingBoards = try context.fetch(FetchDescriptor<Pinboard>())
            var boardsByID = Dictionary(uniqueKeysWithValues: existingBoards.map { ($0.id, $0) })
            var nextBoardOrder = (existingBoards.map(\.displayOrder).max() ?? -1) + 1

            /// Existing entries indexed by ID so duplicate entry IDs are never inserted.
            let existingEntries = try context.fetch(FetchDescriptor<PinboardEntry>())
            var existingEntryIDs = Set(existingEntries.map(\.id))

            /// Demo pinboard definitions referencing the deterministic demo clips.
            let boardBlueprints = makeBoardBlueprints()
            var insertedBoards = 0
            var insertedEntries = 0

            for boardBlueprint in boardBlueprints {
                /// Existing or freshly created demo pinboard.
                let board: Pinboard
                if let existing = boardsByID[boardBlueprint.id] {
                    board = existing
                } else {
                    /// New demo pinboard appended after any existing user boards.
                    let created = Pinboard(
                        name: boardBlueprint.name,
                        displayOrder: nextBoardOrder,
                        colorName: boardBlueprint.color.rawValue
                    )
                    created.id = boardBlueprint.id
                    created.createdAt = now
                    context.insert(created)
                    boardsByID[boardBlueprint.id] = created
                    nextBoardOrder += 1
                    insertedBoards += 1
                    board = created
                }

                for (index, member) in boardBlueprint.members.enumerated() {
                    guard let item = itemsByID[member.clipID] else { continue }
                    item.isPinned = true

                    // Skip if this clip is already linked on the board or entry ID exists.
                    let alreadyLinked = board.entries.contains { $0.clipboardItem?.id == item.id }
                    if alreadyLinked || existingEntryIDs.contains(member.entryID) {
                        continue
                    }

                    /// Pinboard membership linking the demo clip at its deterministic display order.
                    let entry = PinboardEntry(clipboardItem: item, pinboard: board, displayOrder: index)
                    entry.id = member.entryID
                    entry.addedAt = now
                    context.insert(entry)
                    existingEntryIDs.insert(member.entryID)
                    insertedEntries += 1
                }
            }

            if context.hasChanges {
                try context.save()
            }

            return SeedResult(
                insertedItems: insertedItems,
                skippedItems: skippedItems,
                insertedBoards: insertedBoards,
                insertedEntries: insertedEntries
            )
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Clears existing clipboard history and pinboards, then inserts a clean demo dataset.
    /// - Parameters:
    ///   - context: Target `ModelContext` for the debug library.
    ///   - now: Reference timestamp used to offset demo `copiedAt` dates.
    /// - Returns: Counts of freshly inserted demo records.
    @discardableResult
    static func resetAndSeed(into context: ModelContext, now: Date = Date()) throws -> SeedResult {
        try LocalStateReset.resetDatabase(options: [.clipboardHistory, .pinboards], in: context)
        return try seed(into: context, now: now)
    }

    /// Deletes only demo-owned clips, pinboards, and their entries while preserving user-created dev data.
    /// - Parameter context: Target `ModelContext` for the debug library.
    /// - Returns: Counts of deleted demo records.
    @discardableResult
    static func removeDemoData(from context: ModelContext) throws -> RemoveResult {
        if context.hasChanges {
            try context.save()
        }

        do {
            /// All pinboard entries inspected to remove links touching demo items or demo boards.
            let entries = try context.fetch(FetchDescriptor<PinboardEntry>())
            var removedEntries = 0
            var remainingPinnedItemIDs: Set<UUID> = []
            var affectedNonDemoItems: [ClipboardItem] = []

            for entry in entries {
                /// Whether the entry references a demo pinboard.
                let isDemoBoard = entry.pinboard.map { DemoID.allBoardIDs.contains($0.id) } ?? false
                /// Whether the entry references a demo clip.
                let isDemoClip = entry.clipboardItem.map { DemoID.allClipIDs.contains($0.id) } ?? false

                if isDemoBoard || isDemoClip {
                    if let item = entry.clipboardItem, !isDemoClip {
                        affectedNonDemoItems.append(item)
                    }
                    context.delete(entry)
                    removedEntries += 1
                } else if let itemID = entry.clipboardItem?.id {
                    remainingPinnedItemIDs.insert(itemID)
                }
            }

            // Clear `isPinned` on any non-demo clip that only lived inside removed demo pinboards.
            for item in affectedNonDemoItems where !remainingPinnedItemIDs.contains(item.id) {
                item.isPinned = false
            }

            /// Demo pinboards currently stored in the context.
            let boards = try context.fetch(FetchDescriptor<Pinboard>())
                .filter { DemoID.allBoardIDs.contains($0.id) }
            for board in boards {
                context.delete(board)
            }

            /// Demo clipboard items currently stored in the context.
            let items = try context.fetch(FetchDescriptor<ClipboardItem>())
                .filter { DemoID.allClipIDs.contains($0.id) }
            for item in items {
                context.delete(item)
            }

            if context.hasChanges {
                try context.save()
            }

            return RemoveResult(
                removedItems: items.count,
                removedBoards: boards.count,
                removedEntries: removedEntries
            )
        } catch {
            context.rollback()
            throw error
        }
    }

    // MARK: - Demo Fixtures

    /// Builds the full list of English-only, neutral demo fixtures covering every supported `ContentType`.
    private static func makeClipBlueprints() -> [ClipBlueprint] {
        /// Concise English release checklist featured across History, Clip Queue, and Quick Look.
        let checklistText = """
        Release checklist

        Verify universal build
        Write release notes
        Archive design artwork
        """

        /// Swift 6 code snippet triggering monospaced code formatting in cards and Quick Look.
        let codeText = """
        @MainActor
        func scheduleDebounce(
            delay: Duration = .milliseconds(150),
            action: @escaping @MainActor () -> Void
        ) -> Task<Void, Never> {
            Task {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                action()
            }
        }
        """

        /// Primary Apple Design documentation URL string.
        let designURL = "https://developer.apple.com/design/"
        /// Secondary Swift documentation URL string.
        let swiftDocsURL = "https://swift.org/documentation/"

        /// Programmatically rendered 640x400 PNG sample card with transparent corners.
        let sampleImageData = makeSamplePNG(width: VisualSpec.fullWidth, height: VisualSpec.fullHeight)
        /// Pre-rendered 320x200 PNG thumbnail for `ThumbnailImageCache`.
        let sampleThumbData = makeSamplePNG(width: VisualSpec.thumbnailWidth, height: VisualSpec.thumbnailHeight)

        /// Rich text payload and plain-text fallback for testing formatting vs. plain-text paste.
        let richTextFixture = makeSampleRTF()

        /// HTML markup payload and corresponding plain-text summary.
        let htmlMarkup = """
        <div style="font-family: -apple-system, sans-serif; color: #1F2937;">
          <h3 style="color: #D96B43; margin: 0 0 6px;">Popback Release Highlights</h3>
          <p>Local-only clipboard history with <strong>Pinboards</strong>, <em>Quick Look</em>, and sequential <code>Clip Queue</code>.</p>
        </div>
        """
        /// Plain-text representation paired with the HTML payload.
        let htmlPlainText = "Popback Release Highlights\nLocal-only clipboard history with Pinboards, Quick Look, and sequential Clip Queue."

        /// Existing file URL on disk for the single-file Finder card.
        let singleFileURL = resolveExistingSingleFileURL()
        /// Single-file `FileClip` payload.
        let singleFileData = Data(singleFileURL.absoluteString.utf8)

        /// Multiple existing macOS URLs for the Finder file-group card.
        let groupURLs = resolveExistingFileGroupURLs()
        /// Newline-separated absolute file URLs matching `FileClip.rawData`.
        let groupRawData = Data(groupURLs.map(\.absoluteString).joined(separator: "\n").utf8)
        /// Newline-separated filenames matching `FileClip.names`.
        let groupNames = groupURLs.map(\.lastPathComponent).joined(separator: "\n")

        /// Multi-paragraph terminal log exceeding `TextCardContent`'s 900-character preview limit.
        let longLog = makeLongTerminalLog()

        return [
            ClipBlueprint(
                id: DemoID.releaseChecklist,
                contentType: .plainText,
                rawData: Data(checklistText.utf8),
                textContent: checklistText,
                thumbnailData: nil,
                source: SourceApp.notes,
                ageSeconds: 2 * 60,
                userTitle: nil
            ),
            ClipBlueprint(
                id: DemoID.tealColor,
                contentType: .color,
                rawData: Data(VisualSpec.tealHex.utf8),
                textContent: VisualSpec.tealHex,
                thumbnailData: nil,
                source: SourceApp.colorMeter,
                ageSeconds: 4 * 60,
                userTitle: nil
            ),
            ClipBlueprint(
                id: DemoID.brandCardImage,
                contentType: .image,
                rawData: sampleImageData,
                textContent: nil,
                thumbnailData: sampleThumbData,
                source: SourceApp.preview,
                ageSeconds: 6 * 60,
                userTitle: "Brand Preview"
            ),
            ClipBlueprint(
                id: DemoID.designDocsURL,
                contentType: .url,
                rawData: Data(designURL.utf8),
                textContent: designURL,
                thumbnailData: nil,
                source: SourceApp.safari,
                ageSeconds: 8 * 60,
                userTitle: nil
            ),
            ClipBlueprint(
                id: DemoID.fileGroup,
                contentType: .fileURL,
                rawData: groupRawData,
                textContent: groupNames,
                thumbnailData: nil,
                source: SourceApp.finder,
                ageSeconds: 12 * 60,
                userTitle: nil
            ),
            ClipBlueprint(
                id: DemoID.swiftSnippet,
                contentType: .plainText,
                rawData: Data(codeText.utf8),
                textContent: codeText,
                thumbnailData: nil,
                source: SourceApp.xcode,
                ageSeconds: 18 * 60,
                userTitle: "Debounce Helper"
            ),
            ClipBlueprint(
                id: DemoID.richTextRelease,
                contentType: .richText,
                rawData: richTextFixture.rtfData,
                textContent: richTextFixture.plainText,
                thumbnailData: nil,
                source: SourceApp.textEdit,
                ageSeconds: 30 * 60,
                userTitle: nil
            ),
            ClipBlueprint(
                id: DemoID.htmlSnippet,
                contentType: .html,
                rawData: Data(htmlMarkup.utf8),
                textContent: htmlPlainText,
                thumbnailData: nil,
                source: SourceApp.safari,
                ageSeconds: 45 * 60,
                userTitle: nil
            ),
            ClipBlueprint(
                id: DemoID.singleFile,
                contentType: .fileURL,
                rawData: singleFileData,
                textContent: singleFileURL.lastPathComponent,
                thumbnailData: nil,
                source: SourceApp.finder,
                ageSeconds: 75 * 60,
                userTitle: nil
            ),
            ClipBlueprint(
                id: DemoID.longLogText,
                contentType: .plainText,
                rawData: Data(longLog.utf8),
                textContent: longLog,
                thumbnailData: nil,
                source: SourceApp.terminal,
                ageSeconds: 3 * 3600,
                userTitle: nil
            ),
            ClipBlueprint(
                id: DemoID.terracottaColor,
                contentType: .color,
                rawData: Data(VisualSpec.terracottaHex.utf8),
                textContent: VisualSpec.terracottaHex,
                thumbnailData: nil,
                source: SourceApp.colorMeter,
                ageSeconds: 26 * 3600,
                userTitle: "Brand Accent"
            ),
            ClipBlueprint(
                id: DemoID.swiftDocsURL,
                contentType: .url,
                rawData: Data(swiftDocsURL.utf8),
                textContent: swiftDocsURL,
                thumbnailData: nil,
                source: SourceApp.safari,
                ageSeconds: 52 * 3600,
                userTitle: nil
            ),
        ]
    }

    /// Builds the demo pinboard definitions referencing the seeded clips.
    private static func makeBoardBlueprints() -> [BoardBlueprint] {
        [
            BoardBlueprint(
                id: DemoID.snippetsBoard,
                name: "Snippets",
                color: .terracotta,
                members: [
                    (DemoID.snippetsEntryIDs[0], DemoID.releaseChecklist),
                    (DemoID.snippetsEntryIDs[1], DemoID.swiftSnippet),
                    (DemoID.snippetsEntryIDs[2], DemoID.tealColor),
                    (DemoID.snippetsEntryIDs[3], DemoID.designDocsURL),
                ]
            ),
            BoardBlueprint(
                id: DemoID.designBoard,
                name: "Design",
                color: .teal,
                members: [
                    (DemoID.designEntryIDs[0], DemoID.brandCardImage),
                    (DemoID.designEntryIDs[1], DemoID.tealColor),
                    (DemoID.designEntryIDs[2], DemoID.terracottaColor),
                    (DemoID.designEntryIDs[3], DemoID.richTextRelease),
                ]
            ),
        ]
    }

    // MARK: - Payload Generators

    /// Generates a real RTF document and its plain-text companion via `NSAttributedString`.
    /// - Returns: Encoded RTF bytes and plain text string.
    private static func makeSampleRTF() -> (rtfData: Data, plainText: String) {
        /// Styled rich text document combining heading, accent subhead, and body copy.
        let attributed = NSMutableAttributedString()
        /// Heading style.
        let headingAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .bold),
            .foregroundColor: NSColor.labelColor,
        ]
        /// Terracotta highlight style for key callouts.
        let accentAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.85, green: 0.42, blue: 0.26, alpha: 1.0),
        ]
        /// Regular body copy style.
        let bodyAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]

        attributed.append(NSAttributedString(string: "Popback Rich Text Sample\n", attributes: headingAttributes))
        attributed.append(NSAttributedString(string: "Hold Shift while pasting to toggle plain text.\n", attributes: accentAttributes))
        attributed.append(NSAttributedString(
            string: "Use this clip to compare formatted RTF pasting against plain-text stripping in Notes, Pages, or Mail.",
            attributes: bodyAttributes
        ))

        /// Plain string extracted from the attributed document.
        let plainText = attributed.string
        /// Full range covering the entire attributed string.
        let fullRange = NSRange(location: 0, length: attributed.length)
        /// Encoded RTF bytes, falling back to UTF-8 only if AppKit encoding unexpectedly fails.
        let rtfData = (try? attributed.data(
            from: fullRange,
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )) ?? Data(plainText.utf8)

        return (rtfData, plainText)
    }

    /// Renders a crisp, deterministic PNG with rounded transparent corners and stacked-card geometry.
    /// - Parameters:
    ///   - width: Target image width in pixels.
    ///   - height: Target image height in pixels.
    /// - Returns: PNG-encoded image bytes.
    private static func makeSamplePNG(width: Int, height: Int) -> Data {
        /// Standard sRGB device color space for consistent rendering across displays and headless tests.
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        /// RGBA 8-bit premultiplied bitmap info preserving transparent corners for the checkerboard preview.
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)

        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            return Data()
        }

        /// Canvas bounds in pixel coordinates.
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        /// Outer inset so transparent margins expose the image card checkerboard.
        let inset = CGFloat(min(width, height)) * 0.06
        /// Rounded outer card frame.
        let cardRect = bounds.insetBy(dx: inset, dy: inset)
        /// Corner radius scaled proportionally to the image dimensions.
        let cornerRadius = CGFloat(min(width, height)) * 0.10

        ctx.clear(bounds)
        ctx.saveGState()

        // Clip to rounded card and paint a warm terracotta-to-amber brand gradient.
        /// Rounded path clipping the background gradient.
        let cardPath = CGPath(
            roundedRect: cardRect,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
        ctx.addPath(cardPath)
        ctx.clip()

        /// Warm brand gradient stops matching Popback's terracotta palette.
        let gradientColors = [
            CGColor(red: 0.94, green: 0.56, blue: 0.36, alpha: 1.0),
            CGColor(red: 0.78, green: 0.34, blue: 0.21, alpha: 1.0),
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
                end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
                options: []
            )
        }

        // Draw subtle stacked card silhouettes echoing Popback's icon motif.
        /// Rear translucent card layer.
        let backTile = CGRect(
            x: cardRect.minX + cardRect.width * 0.16,
            y: cardRect.minY + cardRect.height * 0.26,
            width: cardRect.width * 0.54,
            height: cardRect.height * 0.48
        )
        /// Front bright card layer offset slightly down-right.
        let frontTile = CGRect(
            x: cardRect.minX + cardRect.width * 0.30,
            y: cardRect.minY + cardRect.height * 0.16,
            width: cardRect.width * 0.54,
            height: cardRect.height * 0.48
        )
        /// Corner radius for the inner card tiles.
        let tileRadius = cornerRadius * 0.55

        ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.28))
        ctx.addPath(CGPath(roundedRect: backTile, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil))
        ctx.fillPath()

        ctx.setFillColor(CGColor(red: 1.0, green: 0.98, blue: 0.96, alpha: 0.94))
        ctx.addPath(CGPath(roundedRect: frontTile, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil))
        ctx.fillPath()

        // Draw three minimalist placeholder text bars inside the front card.
        /// Horizontal inset inside the front tile.
        let barInsetX = frontTile.width * 0.12
        /// Height of each placeholder line bar.
        let barHeight = frontTile.height * 0.09
        /// Width ratios for the three mock text lines.
        let lineRatios: [(yFactor: CGFloat, widthFactor: CGFloat, alpha: CGFloat)] = [
            (0.68, 0.48, 0.85),
            (0.46, 0.72, 0.45),
            (0.28, 0.60, 0.35),
        ]
        for line in lineRatios {
            /// Bar rectangle inside the front card tile.
            let barRect = CGRect(
                x: frontTile.minX + barInsetX,
                y: frontTile.minY + frontTile.height * line.yFactor,
                width: frontTile.width * line.widthFactor,
                height: barHeight
            )
            ctx.setFillColor(CGColor(red: 0.78, green: 0.34, blue: 0.21, alpha: line.alpha))
            ctx.addPath(CGPath(
                roundedRect: barRect,
                cornerWidth: barHeight / 2,
                cornerHeight: barHeight / 2,
                transform: nil
            ))
            ctx.fillPath()
        }

        ctx.restoreGState()

        guard let cgImage = ctx.makeImage() else { return Data() }
        /// Mutable data buffer receiving PNG-encoded bytes.
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return Data()
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return Data() }
        return mutableData as Data
    }

    /// Resolves a guaranteed existing local file for the single-file demo card.
    /// - Returns: Bundled `LICENSE` when running inside the app, or a standard macOS plist fallback.
    private static func resolveExistingSingleFileURL() -> URL {
        if let licenseURL = Bundle.main.url(forResource: "LICENSE", withExtension: nil) {
            return licenseURL
        }
        return URL(fileURLWithPath: "/System/Library/CoreServices/SystemVersion.plist")
    }

    /// Resolves three existing local paths for the multi-file Finder group demo card.
    /// - Returns: Ordered list of at least two existing file URLs on macOS.
    private static func resolveExistingFileGroupURLs() -> [URL] {
        /// Candidate macOS system apps and files that exist on standard macOS 14+ installs.
        let candidates = [
            URL(fileURLWithPath: "/System/Applications/Notes.app"),
            URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
            URL(fileURLWithPath: "/System/Applications/Calculator.app"),
            URL(fileURLWithPath: "/System/Library/CoreServices/SystemVersion.plist"),
            URL(fileURLWithPath: "/etc/hosts"),
        ]
        /// Existing paths from the candidate list, capped at three rows.
        let existing = candidates.filter { FileManager.default.fileExists(atPath: $0.path) }
        if existing.count >= 2 {
            return Array(existing.prefix(3))
        }
        return Array(candidates.prefix(3))
    }

    /// Produces a multi-paragraph terminal output longer than 900 characters to test card fade and Quick Look scrolling.
    /// - Returns: Neutral English build and test summary log text.
    private static func makeLongTerminalLog() -> String {
        """
        $ xcodebuild -project Popback.xcodeproj -scheme Popback -destination 'platform=macOS' test
        Resolve Package Graph
        Resolved source packages:
          KeyboardShortcuts @ 3.1.0

        Build target Popback (Debug)
          SwiftCompile Popback/AppState.swift
          SwiftCompile Popback/Services/ClipboardMonitor.swift
          SwiftCompile Popback/Services/DebugDemoSeeder.swift
          SwiftCompile Popback/Views/HistoryPanelView.swift
          SwiftCompile Popback/Views/ClipboardQuickLookView.swift

        Test Suite 'PopbackTests.xctest' started
          [PASS] CardColorsTests (6 tests, 0.004s)
          [PASS] ClipQueueListTests (8 tests, 0.006s)
          [PASS] ClipQueuePasteboardTests (9 tests, 2.410s)
          [PASS] ContentTypeClassifierTests (12 tests, 0.018s)
          [PASS] DirectPastePermissionGuideTests (5 tests, 0.002s)
          [PASS] HistoryRetentionTests (11 tests, 0.025s)
          [PASS] LibraryBackupTests (7 tests, 0.031s)
          [PASS] LocalStateResetTests (14 tests, 0.044s)
          [PASS] OnboardingModelTests (4 tests, 0.002s)
          [PASS] SourceAppFilterTests (6 tests, 0.003s)
          [PASS] WheelScrollTranslationTests (15 tests, 0.017s)

        Notes for UI verification:
        - Scroll horizontally across cards to inspect bottom fade gradients on long text clips.
        - Press Space over this card to verify Quick Look vertical scrolling and text selection.
        - Press Command-E to edit plain text inline and Command-Z after deleting to verify undo restoration.
        - Filter by Terminal or search for "KeyboardShortcuts" to verify search term highlighting across clipped lines.
        """
    }
}
#endif
