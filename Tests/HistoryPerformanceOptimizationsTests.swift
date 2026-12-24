// Verifies SQLite predicate pushdown & pagination, incremental external-blob backups, lightweight clearable checks, and persisted image metadata.
import AppKit
import SwiftData
import XCTest

@MainActor
final class HistoryPerformanceOptimizationsTests: XCTestCase {

    // MARK: - Helpers

    /// Creates a temporary on-disk SQLite `ModelContainer` so `#Predicate` SQLite translation is exercised for real.
    /// - Parameter directory: Temporary directory holding the test store.
    /// - Returns: Configured `ModelContainer`.
    private func makeDiskContainer(in directory: URL) throws -> ModelContainer {
        /// Full production schema.
        let schema = Schema([
            ClipboardItem.self,
            Pinboard.self,
            PinboardEntry.self,
            ExcludedApp.self,
        ])
        /// Temporary store file URL.
        let storeURL = directory.appendingPathComponent("PerfTest.store")
        /// Isolated disk configuration with CloudKit disabled.
        let config = ModelConfiguration(url: storeURL, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    // MARK: - SQLite Pushdown & Pagination

    func testSQLitePushdownAndPaginationMatchInMemoryFilteringAcrossLargeDataset() throws {
        /// Temporary workspace directory cleaned up on exit.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopbackPerf.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        /// Real SQLite-backed container exercising CoreData predicate translation.
        let container = try makeDiskContainer(in: tempDir)
        /// Main persistence context.
        let context = container.mainContext
        /// Reference timestamp for deterministic ordering across 450 items.
        let baseDate = Date()

        /// All inserted items kept in newest-first order as the ground-truth baseline.
        var allItemsNewestFirst: [ClipboardItem] = []

        for index in 0..<450 {
            /// Cycled content type across records.
            let contentType: ContentType = switch index % 4 {
            case 0: .plainText
            case 1: .richText
            case 2: .url
            default: .html
            }
            /// Cycled source attribution covering bundled, name-only legacy, and unattributed records.
            let source: (name: String?, bundle: String?) = switch index % 3 {
            case 0: ("Notes", "com.apple.Notes")
            case 1: ("LegacyEditor", nil)
            default: (nil, nil)
            }
            /// Searchable body string with periodic keyword markers.
            let text = index.isMultiple(of: 5)
                ? "KeywordAlpha clip #\(index) 备忘内容"
                : "Routine entry #\(index)"

            /// Persisted test clip.
            let clip = ClipboardItem(
                contentType: contentType,
                rawData: Data(text.utf8),
                textContent: text,
                sourceAppName: source.name,
                sourceAppBundleId: source.bundle,
                contentHash: "hash-\(index)"
            )
            // Spread dates across today and 15 days ago to exercise date filters too.
            /// Offset placing newer indices closer to `baseDate` and older indices 15 days back.
            let ageSeconds = index < 300
                ? TimeInterval(index * 2)
                : TimeInterval(15 * 86_400 + index * 2)
            clip.copiedAt = baseDate.addingTimeInterval(-ageSeconds)
            if index == 42 {
                clip.userTitle = "CustomRenamedAlpha"
            }
            context.insert(clip)
            allItemsNewestFirst.append(clip)
        }
        try context.save()

        /// Search state under test.
        let state = SearchState()

        // 1. Unfiltered progressive pagination (200 -> 400 -> 500)
        let firstPage = try state.fetchFilteredItems(in: context, limit: 200)
        XCTAssertEqual(firstPage.map(\.id), Array(allItemsNewestFirst.prefix(200)).map(\.id))

        let secondPage = try state.fetchFilteredItems(in: context, limit: 400)
        XCTAssertEqual(secondPage.map(\.id), Array(allItemsNewestFirst.prefix(400)).map(\.id))

        let fullPages = try state.fetchFilteredItems(in: context, limit: 500)
        XCTAssertEqual(fullPages.map(\.id), allItemsNewestFirst.map(\.id))

        // 2. Pushed-down bundle ID + case-insensitive text search (including userTitle matches)
        state.sourceApp = .bundle("com.apple.Notes")
        state.debouncedSearchText = "alpha"
        let expectedBundleSearch = state.filteredItems(from: allItemsNewestFirst)
        let actualBundleSearch = try state.fetchFilteredItems(in: context, limit: 30)
        XCTAssertFalse(expectedBundleSearch.isEmpty)
        XCTAssertEqual(actualBundleSearch.map(\.id), Array(expectedBundleSearch.prefix(30)).map(\.id))

        // 3. Composite filter: legacy name-only source + content-type subset + Today date filter
        state.reset()
        state.sourceApp = .name("LegacyEditor")
        state.selectedContentTypes = [.plainText, .url]
        state.dateFilter = .today
        let expectedComposite = state.filteredItems(from: allItemsNewestFirst)
        let actualComposite = try state.fetchFilteredItems(in: context, limit: 25)
        XCTAssertFalse(expectedComposite.isEmpty)
        XCTAssertEqual(actualComposite.map(\.id), Array(expectedComposite.prefix(25)).map(\.id))

        // 4. Unattributed (.unknown) source filter with pagination cap
        state.reset()
        state.sourceApp = .unknown
        let expectedUnknown = state.filteredItems(from: allItemsNewestFirst)
        let actualUnknown = try state.fetchFilteredItems(in: context, limit: 40)
        XCTAssertEqual(actualUnknown.count, 40)
        XCTAssertEqual(actualUnknown.map(\.id), Array(expectedUnknown.prefix(40)).map(\.id))
    }

    // MARK: - Incremental Store & External Blob Backup

    func testIncrementalStoreBackupSkipsUnchangedBlobsPrunesDeletedBlobsAndClearsStaleWAL() throws {
        /// Isolated Application Support directory for backup testing.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopbackBackup.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        /// File manager used to stage and inspect backup artifacts.
        let fm = FileManager.default
        /// Primary SQLite store file path.
        let storeURL = tempDir.appendingPathComponent("Popback.store")
        /// Live WAL journal path.
        let walURL = tempDir.appendingPathComponent("Popback.store-wal")
        /// Live external-storage nested blob directory matching SwiftData's layout.
        let externalDir = tempDir
            .appendingPathComponent(".Popback_SUPPORT", isDirectory: true)
            .appendingPathComponent("_EXTERNAL_DATA", isDirectory: true)
        try fm.createDirectory(at: externalDir, withIntermediateDirectories: true)

        /// Unchanged blob that should not be rewritten on subsequent incremental backups.
        let keptBlob = externalDir.appendingPathComponent("UUID-KEPT")
        /// Temporary blob that will be deleted before the second backup pass.
        let removedBlob = externalDir.appendingPathComponent("UUID-REMOVED")
        try Data("store-v1".utf8).write(to: storeURL)
        try Data("wal-v1".utf8).write(to: walURL)
        try Data(repeating: 0xAB, count: 1024).write(to: keptBlob)
        try Data(repeating: 0xCD, count: 512).write(to: removedBlob)

        // First backup mirrors store, WAL, and both external blobs.
        StoreManager.backupStore(at: storeURL)

        /// Mirrored backup external-storage directory.
        let backupExternalDir = tempDir
            .appendingPathComponent(".Popback_SUPPORT.backup", isDirectory: true)
            .appendingPathComponent("_EXTERNAL_DATA", isDirectory: true)
        /// Backed-up copy of `keptBlob`.
        let backedUpKeptBlob = backupExternalDir.appendingPathComponent("UUID-KEPT")
        /// Backed-up copy of `removedBlob`.
        let backedUpRemovedBlob = backupExternalDir.appendingPathComponent("UUID-REMOVED")
        /// Backed-up WAL journal file.
        let backedUpWAL = tempDir.appendingPathComponent("Popback.store.backup-wal")

        XCTAssertTrue(fm.fileExists(atPath: backedUpKeptBlob.path))
        XCTAssertTrue(fm.fileExists(atPath: backedUpRemovedBlob.path))
        XCTAssertTrue(fm.fileExists(atPath: backedUpWAL.path))

        // Stamp a distinct past modification date onto the backed-up kept blob to verify incremental skip.
        /// Sentinel timestamp verifying `backedUpKeptBlob` is not overwritten when unchanged.
        let sentinelDate = Date(timeIntervalSince1970: 1_700_000_000)
        try fm.setAttributes([.modificationDate: sentinelDate], ofItemAtPath: backedUpKeptBlob.path)

        // Simulate WAL checkpoint (live `-wal` removed), one old blob pruned, and one new blob added.
        try fm.removeItem(at: walURL)
        try fm.removeItem(at: removedBlob)
        /// Newly added external blob on the second run.
        let addedBlob = externalDir.appendingPathComponent("UUID-ADDED")
        try Data(repeating: 0xEF, count: 2048).write(to: addedBlob)
        try Data("store-v2-checkpointed".utf8).write(to: storeURL)

        StoreManager.backupStore(at: storeURL)

        // Unchanged blob keeps its sentinel timestamp (zero redundant copy I/O).
        /// Modification timestamp after the second incremental sync.
        let postBackupDate = try XCTUnwrap(
            try fm.attributesOfItem(atPath: backedUpKeptBlob.path)[.modificationDate] as? Date
        )
        XCTAssertEqual(postBackupDate, sentinelDate)
        // Pruned blob is removed from backup, new blob is copied, and stale `.backup-wal` is deleted.
        XCTAssertFalse(fm.fileExists(atPath: backedUpRemovedBlob.path))
        XCTAssertTrue(fm.fileExists(atPath: backupExternalDir.appendingPathComponent("UUID-ADDED").path))
        XCTAssertFalse(fm.fileExists(atPath: backedUpWAL.path))
        XCTAssertEqual(
            try Data(contentsOf: tempDir.appendingPathComponent("Popback.store.backup")),
            Data("store-v2-checkpointed".utf8)
        )
    }

    // MARK: - Lightweight Clearable History Detection & Image Metadata Persistence

    func testHasClearableItemsUsesCountsAndHonorsPinnedAndLegacyBoardProtection() throws {
        /// Temporary directory for SQLite count verification.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopbackClear.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        /// Isolated SQLite container.
        let container = try makeDiskContainer(in: tempDir)
        let context = container.mainContext

        XCTAssertFalse(HistoryRetention.hasClearableItems(in: context))

        /// Explicitly pinned clip on a pinboard.
        let pinnedClip = ClipboardItem(contentType: .plainText, rawData: Data("pinned".utf8), textContent: "pinned", contentHash: "h1")
        pinnedClip.isPinned = true
        /// Legacy imported clip lacking `isPinned == true` but attached to a `PinboardEntry`.
        let legacyBoardClip = ClipboardItem(contentType: .plainText, rawData: Data("legacy".utf8), textContent: "legacy", contentHash: "h2")
        legacyBoardClip.isPinned = false
        /// Pinboard protecting both clips.
        let board = Pinboard(name: "Saved", displayOrder: 0)
        context.insert(board)
        context.insert(pinnedClip)
        context.insert(legacyBoardClip)
        context.insert(PinboardEntry(clipboardItem: pinnedClip, pinboard: board, displayOrder: 0))
        context.insert(PinboardEntry(clipboardItem: legacyBoardClip, pinboard: board, displayOrder: 1))
        try context.save()

        XCTAssertFalse(HistoryRetention.hasClearableItems(in: context))

        /// Ordinary unpinned history clip eligible for clearing.
        let unpinnedClip = ClipboardItem(contentType: .plainText, rawData: Data("temp".utf8), textContent: "temp", contentHash: "h3")
        context.insert(unpinnedClip)
        try context.save()

        XCTAssertTrue(HistoryRetention.hasClearableItems(in: context))
    }

    func testCapturedImagePersistsDimensionsAndFormatsFooterWithoutReReadingRawData() throws {
        /// Temporary directory for isolated SQLite persistence.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopbackImgMeta.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        /// Isolated SQLite container.
        let container = try makeDiskContainer(in: tempDir)
        /// Isolated named pasteboard for image capture.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        /// Sample 64x32 bitmap encoded as PNG.
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 64,
                pixelsHigh: 32,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )
        )
        /// Encoded PNG bytes written to the test pasteboard.
        let pngData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))

        /// Monitor bound to the isolated pasteboard and SQLite store.
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            settleDelay: .zero,
            playsCopySound: false,
            sourceAppProvider: { ClipboardSourceApp(localizedName: "Preview", bundleIdentifier: "com.apple.Preview") }
        )
        monitor.bind(modelContext: container.mainContext)

        pasteboard.clearContents()
        pasteboard.setData(pngData, forType: .png)
        monitor.poll()

        // Clear in-memory cache and open a brand-new ModelContext to prove metadata comes from persisted SQLite columns.
        ClipMetadata.clear()
        /// Fresh context loading only the SQLite row without warm in-memory caches.
        let freshContext = ModelContext(container)
        /// Persisted image item fetched from SQLite.
        let savedItem = try XCTUnwrap(try freshContext.fetch(FetchDescriptor<ClipboardItem>()).first)

        XCTAssertEqual(savedItem.imagePixelWidth, 64)
        XCTAssertEqual(savedItem.imagePixelHeight, 32)
        XCTAssertEqual(savedItem.imageFormatName, "PNG")
        XCTAssertEqual(savedItem.rawByteCount, Int64(pngData.count))

        /// Footer summary reconstructed directly from persisted columns.
        let summary = ClipMetadata.imageFooterSummary(for: savedItem)
        XCTAssertTrue(summary.contains("PNG · 64 × 32 ·"), "Unexpected footer summary: \(summary)")
    }

    // MARK: - Asynchronous Background Search & Debounce State

    func testBackgroundAsyncSearchExecutesOffMainThreadAndResolvesPersistentIDs() async throws {
        /// Temporary directory holding the SQLite store accessed concurrently by a background `ModelContext`.
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PopbackAsyncSearch.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        /// Shared SQLite container.
        let container = try makeDiskContainer(in: tempDir)
        let mainContext = container.mainContext
        let baseDate = Date()

        for index in 0..<120 {
            /// Clip text embedding target keyword on multiples of 7.
            let body = index.isMultiple(of: 7) ? "AsyncTarget item \(index)" : "Noise item \(index)"
            let clip = ClipboardItem(
                contentType: .plainText,
                rawData: Data(body.utf8),
                textContent: body,
                sourceAppName: "Notes",
                sourceAppBundleId: "com.apple.Notes",
                contentHash: "async-\(index)"
            )
            clip.copiedAt = baseDate.addingTimeInterval(-TimeInterval(index))
            mainContext.insert(clip)
        }
        try mainContext.save()

        /// Search state configured with a search query and source filter.
        let state = SearchState()
        state.sourceApp = .bundle("com.apple.Notes")
        state.debouncedSearchText = "asynctarget"

        /// Immutable query snapshot sent to the detached background context.
        let snapshot = state.makeQuerySnapshot(limit: 50)
        /// Matching persistent IDs fetched on a background thread.
        let backgroundIDs = try await SearchState.fetchMatchingIDsInBackground(
            snapshot: snapshot,
            container: container
        )
        /// Resolved items on `mainContext`.
        let resolvedItems = backgroundIDs.compactMap { mainContext.model(for: $0) as? ClipboardItem }
        /// Synchronous reference query for exact order & membership comparison.
        let expectedItems = try state.fetchFilteredItems(in: mainContext, limit: 50)

        XCTAssertFalse(resolvedItems.isEmpty)
        XCTAssertEqual(resolvedItems.map(\.id), expectedItems.map(\.id))
    }

    func testTypingDebounceMaintainsContinuousSearchingIndicatorAndClearsInstantly() async throws {
        /// Search state under rapid simulated typing.
        let state = SearchState()
        XCTAssertFalse(state.isSearching)

        // Rapid keystrokes keep `debouncedSearchText` untouched while immediately showing `isSearching`.
        state.updateSearch("s")
        XCTAssertTrue(state.isSearching)
        XCTAssertTrue(state.isDebouncing)
        XCTAssertEqual(state.debouncedSearchText, "")

        state.updateSearch("sw")
        state.updateSearch("swi")
        XCTAssertEqual(state.debouncedSearchText, "")
        XCTAssertFalse(state.hasCommittedCriteria)

        // Wait past the 220ms debounce window: `debouncedSearchText` commits and hands off seamlessly to `isExecutingQuery`.
        try await Task.sleep(for: .milliseconds(270))
        XCTAssertEqual(state.debouncedSearchText, "swi")
        XCTAssertFalse(state.isDebouncing)
        XCTAssertTrue(state.isExecutingQuery)
        XCTAssertTrue(state.isSearching, "Indicator must stay active without flickering off before async query completes")

        state.finishQueryExecution()
        XCTAssertFalse(state.isSearching)

        // Clearing the input resets immediately without waiting for another 220ms debounce cycle.
        state.updateSearch("swif")
        XCTAssertTrue(state.isSearching)
        state.updateSearch("")
        XCTAssertFalse(state.isSearching)
        XCTAssertEqual(state.debouncedSearchText, "")
    }
}
