// Modified for Popback on 2026-11-27. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SwiftData
import KeyboardShortcuts

struct PanelToast: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let systemImage: String
}

@MainActor
@Observable
final class AppState {
    /// The one app-wide instance. Owned here rather than by SwiftUI state so it can
    /// never be recreated behind the hotkey and clipboard timer that point at it.
    static let shared = AppState()

    let clipboardMonitor = ClipboardMonitor()
    let pasteService = PasteService()
    let panelController = PanelController()
    let searchState = SearchState()
    /// Isolated live card-frame store read by Quick Look to anchor above the target card.
    let cardAnchors = CardAnchorStore()
    /// Live card color preferences for settings and every panel hosting view.
    let cardColors: CardColors

    /// Creates an app state instance with either shared or isolated card color preferences.
    /// - Parameter cardColors: Card header color store; defaults to the installation's shared preferences.
    init(cardColors: CardColors = CardColors()) {
        self.cardColors = cardColors
    }
    let clipQueue = ClipQueue()
    /// Set while the queue shortcut waits to be let go before starting the queue.
    @ObservationIgnored private var isStartingClipQueue = false
    let clipUndo = ClipUndoStack()
    let directPastePermission = DirectPastePermissionMonitor()
    /// Shared Launch at Login coordinator for Onboarding and Settings.
    let launchAtLogin = LaunchAtLoginService()
    let updater = AppUpdater()

    var selectedTab: PanelTab = .history
    /// Published by NavigationBarView so shortcuts follow its exact display order.
    var orderedPinboardIDs: [UUID] = []
    var previewItem: ClipboardItem?
    var panelToast: PanelToast?
    var panelPresentationID = 0
    /// Incremented whenever persisted clipboard history or pinboard flags change, replacing broad CoreData observers.
    private(set) var historyRevision = 0
    /// Coordinates leading-edge scroll resets when copies arrive while the panel is closed.
    private var historyScrollResetTracker = HistoryScrollResetTracker()
    /// Monotonic token observed by `CardGridView` to snap its horizontal scroll view to `x = 0` without animation.
    var historyScrollResetGeneration: Int { historyScrollResetTracker.generation }
    var draggedClipboardItemID: UUID?
    /// Set while a card is dragged out of a pinboard, so dropping it on
    /// another pinboard's tab moves it there instead of copying it.
    struct DraggedPinboardEntry {
        let entryID: UUID
        let clipID: UUID
        let pinboardID: UUID
    }
    @ObservationIgnored var draggedPinboardEntry: DraggedPinboardEntry?
    /// The clip whose text is being edited in the preview (#54).
    var editingClipID: UUID?
    /// The card under the pointer. Space previews it instead of the selected
    /// card (#26).
    var hoveredClipID: UUID?
    /// True while ⌘ alone is held with the panel open: tabs show the number
    /// that ⌘-number jumps to (#53).
    var showsTabShortcutHints = false
    /// True while the pinboard create/edit popover is presented above the navigation bar.
    var isPinboardEditorPresented = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    private(set) var modelContainer: ModelContainer?

    /// Cached filtered items for keyboard navigation (updated by CardGridView)
    var currentFilteredItems: [ClipboardItem] = []

    @ObservationIgnored private var hasStarted = false
    /// Settings > General > Show Icon in Menu Bar. Missing means on (#25).
    nonisolated static let showsMenuBarIconDefaultsKey = "showMenuBarIcon"
    /// Requested Settings sidebar pane to jump to when Settings opens or is already open.
    var requestedSettingsPane: SettingsPane?
    /// SwiftUI's `openSettings`, captured from the panel's content (built at
    /// launch) so AppKit paths can open Settings without the menu bar item:
    /// reopening the app and the panel's Settings item.
    @ObservationIgnored var openSettingsAction: (@MainActor () -> Void)?

    func start(modelContext: ModelContext, modelContainer: ModelContainer) {
        // App.init may run more than once; start the monitor and hotkeys only once.
        guard !hasStarted else { return }
        hasStarted = true
        self.modelContainer = modelContainer
        clipQueue.attach(to: self)
        URLCommandHandler.shared.install(appState: self)
        clipboardMonitor.onCapture = { [weak self] item in
            guard let self else { return }
            self.clipQueue.capture(item)
            self.historyScrollResetTracker.recordCapture(
                isPanelActivelyPresented: self.panelController.isActivelyPresented
            )
            self.bumpHistoryRevision()
        }
        clipboardMonitor.start(modelContext: modelContext)
        panelController.onPanelWillHide = { [weak self] in
            self?.clearTransientPanelState()
        }
        setupHotkey()
        directPastePermission.start()
        launchAtLogin.start()

        // Render the panel once off screen so the first hotkey press is instant.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, let container = self.modelContainer else { return }
            self.panelController.prewarm(modelContainer: container, appState: self)
        }

        // Recover stale Accessibility entries after updates: silently clean up after manual
        // replacements, and actively guide re-authorization after an in-app update relaunch.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self else { return }
            self.directPastePermission.handleLaunchRecovery { [weak self] didClearStaleEntry in
                self?.presentPostUpdateDirectPastePermissionAlert(didClearStaleEntry: didClearStaleEntry)
            }
        }

        // Opt-in daily update check after launch settles (off by default).
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.updater.performBackgroundCheckIfEnabled()
        }
    }

    /// Presents history on the display selected in Appearance settings.
    /// - Parameter toggleIfVisible: Allows the shortcut to close history on that display.
    func openPanel(toggleIfVisible: Bool = false) {
        guard let container = modelContainer else { return }
        directPastePermission.refresh()
        panelController.present(modelContainer: container, appState: self, toggleIfVisible: toggleIfVisible)
    }

    /// Starts or ends the Clip Queue.
    /// - Parameter fromShortcut: started with its keyboard shortcut, so the front
    ///   app's selection can be copied in as the first item
    func toggleClipQueue(fromShortcut: Bool = false) {
        // Only the shortcut leaves the user's app in front; the menu bar and URL
        // starts have no selection to copy.
        guard fromShortcut, !clipQueue.isActive, SelectionCopy.isEnabled else {
            clipQueue.toggle()
            return
        }
        // A second press while still waiting: the first one is starting it.
        guard !isStartingClipQueue else { return }
        isStartingClipQueue = true
        /// The queue shortcut's key, still held down as it fires.
        let shortcutKey = KeyboardShortcuts.getShortcut(for: .toggleClipQueue).map { CGKeyCode($0.carbonKeyCode) }
        Task { @MainActor in
            // Let go of the shortcut, then the queue appears, then ⌘C fills it:
            // the copy lands in a queue the user can already see.
            /// Whether the keys came up in time; if not, the queue starts empty.
            let released = await SelectionCopy.waitForRelease(of: shortcutKey)
            isStartingClipQueue = false
            clipQueue.start()
            if released { SelectionCopy.copy() }
        }
    }

    /// Notifies visible panel views that persisted clipboard history records were inserted, edited, or deleted.
    func bumpHistoryRevision() {
        historyRevision &+= 1
    }

    /// Advances `panelPresentationID` and consumes any pending leading-edge scroll reset before the panel's first frame renders.
    /// - Returns: `true` when the history shelf should snap back to the leading card immediately.
    @discardableResult
    func preparePanelForPresentation() -> Bool {
        panelPresentationID += 1
        /// Whether a new copy or explicit state reset occurred while the panel was closed.
        let shouldReset = historyScrollResetTracker.consumeForPresentation()
        if shouldReset, selectedTab == .history {
            searchState.snapSelectionToLeading()
        }
        return shouldReset
    }

    func selectForPreview(_ item: ClipboardItem?) {
        previewItem = item
    }

    func showToast(_ message: String, systemImage: String = "checkmark.circle.fill") {
        toastTask?.cancel()
        panelToast = PanelToast(message: message, systemImage: systemImage)
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1400))
            guard !Task.isCancelled else { return }
            panelToast = nil
        }
    }

    /// Shared paste path for panel and pinboard cards.
    /// - Parameter asPlainText: `nil` resolves from the setting combined with the Shift modifier.
    func paste(_ item: ClipboardItem, asPlainText: Bool? = nil) {
        // Picking a clip replaces the item the queue lined up, and the next
        // ⌘V would then drop the wrong one from the queue. End it instead.
        clipQueue.stop()
        pasteService.paste(item: item, asPlainText: asPlainText)
        SoundFeedback.playPaste()
        // ⌘V has to reach the app behind the panel, so send it once the
        // panel is off screen and no longer the key window.
        directPastePermission.refresh(force: true)
        if directPastePermission.isReady {
            hidePanel(resetState: true, then: { _ = DirectPaste.sendPasteShortcut() })
        } else if directPastePermission.consumePastePrompt() {
            hidePanel(resetState: true, then: { [weak self] in
                self?.presentDirectPastePermissionAlert()
            })
        } else {
            hidePanel(resetState: true)
        }
    }

    // MARK: - Direct Paste Guidance & Local State Maintenance

    /// Closes the panel if visible and opens System Settings > Accessibility.
    func openDirectPasteAccessibilitySettings() {
        let open: @MainActor @Sendable () -> Void = {
            DirectPaste.openAccessibilitySettingsWithPrompt()
        }
        if panelController.isVisible {
            panelController.discardQuickLookPreviousApp()
            hidePanel(then: open)
        } else {
            open()
        }
    }

    /// Resets the maintenance categories selected by the user in Settings > About.
    /// - Parameter options: Set of `ResetOption` categories confirmed by the user.
    func resetMaintenance(_ options: Set<ResetOption>) throws {
        guard !options.isEmpty else { return }

        /// Whether clipboard history or pinboards will be modified.
        let touchesClips = options.contains(.clipboardHistory) || options.contains(.pinboards)
        if touchesClips {
            clipQueue.stop()
            clipUndo.clear()
            cardAnchors.clear()
            previewItem = nil
            editingClipID = nil
            searchState.reset()
            selectedTab = .history
            historyScrollResetTracker.requestResetOnNextPresentation()
        }

        if let context = modelContainer?.mainContext {
            try LocalStateReset.resetDatabase(options: options, in: context)
        }

        directPastePermission.resetLocalState(options: options)

        if options.contains(.windowAndCache) {
            ThumbnailImageCache.clear()
            AppIconProvider.clear()
            ClipMetadata.clear()
        }

        if options.contains(.preferences) {
            cardColors.restoreDefaults()
            KeyboardShortcuts.reset(.toggleHistoryPanel, .toggleClipQueue, .clearHistory)
            NSApp.appearance = nil
        }

        if options.contains(.excludedApps) {
            clipboardMonitor.loadExcludedApps()
        }
        if touchesClips {
            bumpHistoryRevision()
        }
    }

    #if DEBUG
    // MARK: - Debug Demo Data

    /// Applies `--seed-demo` or `--reset-demo` launch arguments in Debug builds.
    func applyDebugLaunchArgumentsIfNeeded() {
        guard let mode = DebugDemoSeeder.launchMode() else { return }
        switch mode {
        case .seed:
            seedDemoData(resetExisting: false)
        case .resetAndSeed:
            seedDemoData(resetExisting: true)
        }
    }

    /// Populates the debug library with deterministic demo clips and pinboards.
    /// - Parameter resetExisting: Clears existing history and pinboards before seeding when `true`.
    func seedDemoData(resetExisting: Bool) {
        guard let context = modelContainer?.mainContext else { return }
        if resetExisting {
            resetTransientClipUIState()
        }
        do {
            if resetExisting {
                try DebugDemoSeeder.resetAndSeed(into: context)
            } else {
                try DebugDemoSeeder.seed(into: context)
            }
            ThumbnailImageCache.clear()
            ClipMetadata.clear()
            bumpHistoryRevision()
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Removes only demo-owned clips and pinboards while keeping other debug history intact.
    func removeDemoData() {
        guard let context = modelContainer?.mainContext else { return }
        resetTransientClipUIState()
        do {
            try DebugDemoSeeder.removeDemoData(from: context)
            ThumbnailImageCache.clear()
            ClipMetadata.clear()
            bumpHistoryRevision()
        } catch {
            NSApp.presentError(error)
        }
    }

    /// Clears transient panel, undo, and queue state before bulk debug mutations.
    private func resetTransientClipUIState() {
        clipQueue.stop()
        clipUndo.clear()
        cardAnchors.clear()
        previewItem = nil
        editingClipID = nil
        searchState.reset()
        selectedTab = .history
        historyScrollResetTracker.requestResetOnNextPresentation()
    }
    #endif

    private func presentDirectPastePermissionAlert() {
        DirectPastePermissionAlert.present(
            showManualRemovalHint: directPastePermission.didAutoResetFail,
            onOpenSettings: { [weak self] in
                self?.openDirectPasteAccessibilitySettings()
            },
            onTurnOff: { [weak self] in
                self?.directPastePermission.disableDirectPaste()
            }
        )
    }

    /// Presents a one-time Accessibility guidance dialog after an in-app update relaunches
    /// without a valid grant.
    /// - Parameter didClearStaleEntry: Whether the previous version's stale TCC entry was cleared automatically.
    private func presentPostUpdateDirectPastePermissionAlert(didClearStaleEntry: Bool) {
        DirectPastePermissionAlert.presentPostUpdate(
            appVersion: updater.currentVersionString,
            didClearStaleEntry: didClearStaleEntry,
            onOpenSettings: { [weak self] in
                self?.openDirectPasteAccessibilitySettings()
            },
            onTurnOff: { [weak self] in
                self?.directPastePermission.disableDirectPaste()
            }
        )
    }

    // MARK: - Deleting with undo (#45)

    /// Deletes a clip from history, records an undo snapshot, and prunes cached navigation items immediately.
    /// - Parameter item: Live `ClipboardItem` to delete.
    func deleteClip(_ item: ClipboardItem) {
        guard let context = modelContainer?.mainContext,
              !item.isDeleted,
              item.modelContext != nil else { return }
        /// Persistent row identity captured before deletion so `currentFilteredItems` drops it immediately.
        let deletedModelID = item.persistentModelID
        if hoveredClipID == item.id { hoveredClipID = nil }
        guard clipUndo.deleteClip(item, in: context) else { return }
        // Keep keyboard navigation cache in sync before `@Query` delivers its next pass.
        currentFilteredItems.removeAll {
            $0.persistentModelID == deletedModelID || $0.isDeleted || $0.modelContext == nil
        }
        searchState.ensureSelection(itemCount: currentFilteredItems.count)
        bumpHistoryRevision()
        showToast(String(localized: "Deleted. Press \u{2318}Z to undo."), systemImage: "trash")
    }

    /// Removes a clip entry from a pinboard, records an undo snapshot, and prunes cached navigation items immediately.
    /// - Parameter entry: Live `PinboardEntry` to remove.
    func removeFromPinboard(_ entry: PinboardEntry) {
        guard let context = modelContainer?.mainContext,
              !entry.isDeleted,
              entry.modelContext != nil else { return }
        /// Persistent identity of the entry's backing clip for immediate pinboard navigation pruning.
        let removedClipModelID = entry.clipboardItem?.persistentModelID
        /// Identifier of the pinboard owning `entry`.
        let entryPinboardID = entry.pinboard?.id
        guard clipUndo.removeEntry(entry, in: context) else { return }
        if let entryPinboardID,
           selectedTab == .pinboard(entryPinboardID),
           let removedClipModelID {
            currentFilteredItems.removeAll {
                $0.persistentModelID == removedClipModelID || $0.isDeleted || $0.modelContext == nil
            }
            searchState.ensureSelection(itemCount: currentFilteredItems.count)
        }
        showToast(String(localized: "Removed from pinboard. Press \u{2318}Z to undo."), systemImage: "pin.slash")
    }

    // MARK: - Editing (#54)

    /// Only plain text for now: editing rich text or HTML as text would drop
    /// its formatting.
    nonisolated static func canEdit(_ item: ClipboardItem) -> Bool {
        item.contentType == .plainText
    }

    func editClip(_ item: ClipboardItem) {
        panelController.beginEditing(item)
    }

    func saveEdit(_ item: ClipboardItem, text: String) {
        editingClipID = nil
        guard let context = modelContainer?.mainContext, text != item.textContent else { return }
        clipUndo.editText(of: item, to: text, in: context)
        bumpHistoryRevision()
        showToast(String(localized: "Saved. Press \u{2318}Z to undo."), systemImage: "pencil")
    }

    func cancelEdit() {
        editingClipID = nil
    }

    func moveToPinboard(_ entry: PinboardEntry, destination: Pinboard) {
        guard let context = modelContainer?.mainContext else { return }
        clipUndo.moveEntry(entry, to: destination, in: context)
        showToast(String(localized: "Moved to \(destination.name). Press \u{2318}Z to undo."), systemImage: "arrow.right.circle")
    }

    /// Handles a clip dropped on a pinboard tab. Returns false when the drag
    /// did not come from a pinboard, so the caller adds the clip instead.
    func dropDraggedPinboardEntry(clipID: UUID, on pinboardID: UUID) -> Bool {
        guard let drag = draggedPinboardEntry, drag.clipID == clipID else { return false }
        draggedPinboardEntry = nil
        guard drag.pinboardID != pinboardID, let context = modelContainer?.mainContext else { return true }
        let entryID = drag.entryID
        var entries = FetchDescriptor<PinboardEntry>(predicate: #Predicate { $0.id == entryID })
        entries.fetchLimit = 1
        var boards = FetchDescriptor<Pinboard>(predicate: #Predicate { $0.id == pinboardID })
        boards.fetchLimit = 1
        if let entry = try? context.fetch(entries).first, let board = try? context.fetch(boards).first {
            moveToPinboard(entry, destination: board)
        }
        return true
    }

    /// Returns false when there was nothing to restore.
    @discardableResult
    func undoDeletion() -> Bool {
        guard let context = modelContainer?.mainContext, clipUndo.undo(in: context) else { return false }
        bumpHistoryRevision()
        showToast(String(localized: "Restored"), systemImage: "arrow.uturn.backward")
        return true
    }

    /// Hides the panel, clearing transient UI state while keeping search, tab,
    /// and selection intact unless `resetState` is true (used after pasting).
    func hidePanel(
        resetState: Bool = false,
        then completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        clearTransientPanelState()
        if resetState {
            searchState.reset()
            selectedTab = .history
            historyScrollResetTracker.requestResetOnNextPresentation()
        }
        panelController.hidePanel(then: completion)
    }

    private func clearTransientPanelState() {
        previewItem = nil
        hoveredClipID = nil
        draggedPinboardEntry = nil
        editingClipID = nil
        isPinboardEditorPresented = false
        panelToast = nil
        toastTask?.cancel()
        draggedClipboardItemID = nil
    }

    /// Opens Settings directly to the About pane and triggers an update check when needed.
    func checkForUpdates() {
        requestedSettingsPane = .about
        openSettings()
        if case .available = updater.state {
            return
        }
        updater.checkForUpdates(userInitiated: true)
    }

    /// Opens Settings in front, closing the panel first if it is open.
    func openSettings() {
        let open: @MainActor @Sendable () -> Void = { [weak self] in
            self?.openSettingsAction?()
            SettingsWindowFront.bring()
        }
        if panelController.isVisible {
            panelController.discardQuickLookPreviousApp()
            hidePanel(then: open)
        } else {
            open()
        }
    }

    func finishClipboardDrag() {
        draggedClipboardItemID = nil
        searchState.ensureSelection(itemCount: currentFilteredItems.count)
        panelController.restoreKeyboardNavigationFocus(activateApp: true)

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            panelController.restoreKeyboardNavigationFocus(activateApp: true)
        }
    }

    var clearHistoryRequested = false

    /// Menu tracking can deliver one physical key press through multiple event monitors.
    @ObservationIgnored private var panelHotkeyFilter = RepeatedPressFilter()
    /// The queue shortcut can be used immediately after the history shortcut.
    @ObservationIgnored private var queueHotkeyFilter = RepeatedPressFilter()

    /// Registers the history, queue and clear-history shortcuts once at launch.
    private func setupHotkey() {
        KeyboardShortcuts.onKeyDown(for: .toggleHistoryPanel) { [weak self] in
            Task { @MainActor in
                guard let self, self.panelHotkeyFilter.accept() else { return }
                self.openPanel(toggleIfVisible: true)
            }
        }
        KeyboardShortcuts.onKeyDown(for: .toggleClipQueue) { [weak self] in
            Task { @MainActor in
                guard let self, self.queueHotkeyFilter.accept() else { return }
                self.toggleClipQueue(fromShortcut: true)
            }
        }
        KeyboardShortcuts.onKeyDown(for: .clearHistory) { [weak self] in
            Task { @MainActor in
                guard self?.panelController.isVisible == true else { return }
                self?.clearHistoryRequested = true
            }
        }
    }
}
