// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftData
import XCTest

final class LocalStateResetTests: XCTestCase {
    func testDefaultSelectionExcludesSensitiveOptions() {
        XCTAssertEqual(ResetOption.defaultSelection, [.promptsAndTips, .windowAndCache])
        XCTAssertFalse(ResetOption.containsSensitive(ResetOption.defaultSelection))
        for option in ResetOption.sensitiveOptions {
            XCTAssertTrue(option.isSensitive)
            XCTAssertFalse(ResetOption.defaultSelection.contains(option))
        }
    }

    func testResetClearsPromptsLocalDefaultsAndTempFilesWithoutTouchingPreferences() throws {
        /// Isolated UserDefaults suite avoiding host app preferences.
        let suiteName = "io.github.share-man-man.popback.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        /// Temporary directory holding mock cached paste images.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PopbackResetTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        /// Sample temporary image file removed by `.windowAndCache`.
        let tempFile = tempDir.appendingPathComponent("sample.png")
        try Data("png".utf8).write(to: tempFile)

        // Seed local state that should be cleared by default options.
        var guide = DirectPastePermissionGuide()
        guide.dismissPanelBanner()
        XCTAssertTrue(guide.isBannerDismissed)
        XCTAssertTrue(guide.hasPromptedForRevocation)

        defaults.set(true, forKey: LocalStateReset.onboardingCompletedKey)
        defaults.set(Date(), forKey: AppUpdateDefaults.lastCheckDateKey)
        defaults.set("0.2.0", forKey: AppUpdateDefaults.skippedVersionKey)
        AccessibilityRecoveryPlanner.markPendingInAppUpdate(fromFingerprint: "cdhash:030", in: defaults)
        ClipQueuePlacement(fromLeft: true, horizontalInset: 20, topInset: 30).save(to: defaults)
        ClipQueueWindowSize.save(CGSize(width: 340, height: 380), to: defaults)

        // Seed user preferences that must remain intact when `.preferences` is unchecked.
        DirectPaste.setEnabled(false, in: defaults)
        defaults.set("Dark", forKey: "appTheme")
        defaults.set(500, forKey: "historyLimit")
        defaults.set(true, forKey: AppUpdateDefaults.autoCheckKey)

        LocalStateReset.reset(guide: &guide, defaults: defaults, tempDirectory: tempDir)

        // Prompt flags reset and re-arm guidance.
        XCTAssertFalse(guide.isBannerDismissed)
        XCTAssertFalse(guide.hasPromptedForRevocation)
        XCTAssertTrue(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: false))
        XCTAssertTrue(guide.consumePastePrompt(isEnabled: true, hasPermission: false))

        // Local ephemeral defaults removed.
        XCTAssertNil(defaults.object(forKey: LocalStateReset.onboardingCompletedKey))
        XCTAssertNil(defaults.object(forKey: AppUpdateDefaults.lastCheckDateKey))
        XCTAssertNil(defaults.object(forKey: AppUpdateDefaults.skippedVersionKey))
        XCTAssertNil(defaults.object(forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey))
        XCTAssertNil(ClipQueuePlacement.load(from: defaults))
        XCTAssertNil(ClipQueueWindowSize.load(minimum: CGSize(width: 240, height: 140), from: defaults))

        // Temp files removed while leaving directory intact.
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.path))

        // User preferences untouched.
        XCTAssertFalse(DirectPaste.isEnabled(in: defaults))
        XCTAssertEqual(defaults.string(forKey: "appTheme"), "Dark")
        XCTAssertEqual(defaults.integer(forKey: "historyLimit"), 500)
        XCTAssertTrue(defaults.bool(forKey: AppUpdateDefaults.autoCheckKey))
    }

    func testSelectingPreferencesOnlyClearsPreferencesWithoutTouchingPromptsOrWindow() throws {
        /// Isolated defaults domain for testing selective preference resets.
        let suiteName = "io.github.share-man-man.popback.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var guide = DirectPastePermissionGuide()
        defaults.set(true, forKey: LocalStateReset.onboardingCompletedKey)
        ClipQueueWindowSize.save(CGSize(width: 340, height: 380), to: defaults)
        DirectPaste.setEnabled(false, in: defaults)
        defaults.set("Dark", forKey: "appTheme")
        defaults.set(500, forKey: "historyLimit")
        defaults.set(true, forKey: AppUpdateDefaults.autoCheckKey)

        LocalStateReset.reset(options: [.preferences], guide: &guide, defaults: defaults)

        // Preferences cleared and Direct Paste returns to its default enabled state.
        XCTAssertNil(defaults.object(forKey: DirectPaste.enabledDefaultsKey))
        XCTAssertTrue(DirectPaste.isEnabled(in: defaults))
        XCTAssertNil(defaults.object(forKey: "appTheme"))
        XCTAssertNil(defaults.object(forKey: "historyLimit"))
        XCTAssertNil(defaults.object(forKey: AppUpdateDefaults.autoCheckKey))

        // Unselected prompt and window keys remain untouched.
        XCTAssertTrue(defaults.bool(forKey: LocalStateReset.onboardingCompletedKey))
        XCTAssertNotNil(ClipQueueWindowSize.load(minimum: CGSize(width: 240, height: 140), from: defaults))
    }

    @MainActor
    func testSelectiveDatabaseResetsPreserveUnselectedSensitiveCategories() throws {
        /// In-memory SwiftData container keeping tests completely isolated from disk.
        let container = try makeInMemoryContainer()
        let context = container.mainContext

        try seedSampleLibrary(in: context)

        // 1. Resetting only excluded apps leaves history and pinboards intact.
        try LocalStateReset.resetDatabase(options: [.excludedApps], in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExcludedApp>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ClipboardItem>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Pinboard>()), 1)

        // 2. Resetting only clipboard history deletes unpinned items while preserving pinned board clips.
        try LocalStateReset.resetDatabase(options: [.clipboardHistory], in: context)
        /// Remaining clips after clearing unpinned history.
        let remainingAfterHistoryClear = try context.fetch(FetchDescriptor<ClipboardItem>())
        XCTAssertEqual(remainingAfterHistoryClear.count, 1)
        XCTAssertEqual(remainingAfterHistoryClear.first?.textContent, "Pinned note")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Pinboard>()), 1)

        // 3. Resetting only pinboards removes boards and clears `isPinned`, keeping clips in history.
        try LocalStateReset.resetDatabase(options: [.pinboards], in: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Pinboard>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PinboardEntry>()), 0)
        /// Clip kept in history with its pin flag cleared.
        let keptClip = try XCTUnwrap(try context.fetch(FetchDescriptor<ClipboardItem>()).first)
        XCTAssertEqual(keptClip.textContent, "Pinned note")
        XCTAssertFalse(keptClip.isPinned)
    }

    @MainActor
    func testResettingHistoryAndPinboardsTogetherDeletesAllClipsAndBoards() throws {
        /// In-memory container verifying combined destructive wipe.
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        try seedSampleLibrary(in: context)

        try LocalStateReset.resetDatabase(options: [.clipboardHistory, .pinboards], in: context)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ClipboardItem>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Pinboard>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PinboardEntry>()), 0)
        // Excluded apps not selected, so it stays intact.
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ExcludedApp>()), 1)
    }

    @MainActor
    func testClipUndoStackClearDiscardsPendingSnapshots() throws {
        /// In-memory container for verifying undo stack clearing after a reset.
        let container = try makeInMemoryContainer()
        let context = container.mainContext
        /// Sample clip deleted into the undo stack.
        let clip = ClipboardItem(
            contentType: .plainText,
            rawData: Data("secret".utf8),
            textContent: "secret",
            contentHash: "hash-secret"
        )
        context.insert(clip)
        try context.save()

        /// Undo stack tracking clip deletions.
        let undoStack = ClipUndoStack()
        undoStack.deleteClip(clip, in: context)
        XCTAssertTrue(undoStack.canUndo)

        undoStack.clear()
        XCTAssertFalse(undoStack.canUndo)
        XCTAssertFalse(undoStack.undo(in: context))
    }

    // MARK: - Helpers

    /// Creates an isolated in-memory SwiftData container with the full Popback schema.
    @MainActor
    private func makeInMemoryContainer() throws -> ModelContainer {
        /// Schema covering all persisted models used by maintenance reset.
        let schema = Schema([
            ClipboardItem.self,
            Pinboard.self,
            PinboardEntry.self,
            ExcludedApp.self,
        ])
        /// In-memory store configuration ensuring zero disk side effects.
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// Inserts one unpinned clip, one pinned clip on a pinboard, and one excluded app.
    /// - Parameter context: Target SwiftData model context.
    @MainActor
    private func seedSampleLibrary(in context: ModelContext) throws {
        /// Regular unpinned clipboard history item.
        let unpinned = ClipboardItem(
            contentType: .plainText,
            rawData: Data("Temp note".utf8),
            textContent: "Temp note",
            contentHash: "hash-unpinned"
        )
        /// Clip saved onto a pinboard.
        let pinned = ClipboardItem(
            contentType: .plainText,
            rawData: Data("Pinned note".utf8),
            textContent: "Pinned note",
            contentHash: "hash-pinned"
        )
        pinned.isPinned = true

        /// Sample pinboard holding `pinned`.
        let board = Pinboard(name: "Favorites")
        /// Join entry linking `pinned` to `board`.
        let entry = PinboardEntry(clipboardItem: pinned, pinboard: board)
        /// Sample excluded privacy app.
        let excluded = ExcludedApp(bundleId: "com.example.vault", appName: "Vault")

        context.insert(unpinned)
        context.insert(pinned)
        context.insert(board)
        context.insert(entry)
        context.insert(excluded)
        try context.save()
    }
}
