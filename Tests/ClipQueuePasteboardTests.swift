// Modified for Popback on 2026-11-27. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import XCTest

/// Uses a private named pasteboard, never the general one.
@MainActor
final class ClipQueuePasteboardTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private var board: ClipQueuePasteboard!
    private var pastes = 0
    private var replaces = 0
    private var keyboard = ClipQueuePasteboard.Keyboard(lastKeyDown: .distantPast, commandHeld: false)

    override func setUp() async throws {
        pasteboard = NSPasteboard(name: .init("io.github.share-man-man.popbackTests.queue.\(UUID().uuidString)"))
        board = ClipQueuePasteboard(pasteboard: pasteboard)
        pastes = 0
        replaces = 0
        keyboard = .init(lastKeyDown: .distantPast, commandHeld: false)
        board.onPaste = { [unowned self] in pastes += 1 }
        board.onReplace = { [unowned self] in replaces += 1 }
        board.keyboard = { [unowned self] in keyboard }
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
    }

    private func place(_ text: String) {
        board.place([[(.string, Data(text.utf8)), (.rtf, Data("{\\rtf1 \(text)}".utf8))]])
    }

    /// ⌘V pressed after the item was placed.
    private func pressPaste() {
        keyboard = .init(lastKeyDown: Date().addingTimeInterval(0.001), commandHeld: true)
    }

    private func settle() async throws {
        try await Task.sleep(for: ClipQueuePasteboard.settleDelay + .milliseconds(150))
    }

    func testMarksTheItemSoClipboardHistoryLeavesItAlone() {
        place("a")
        let types = pasteboard.types ?? []
        for marker in ClipQueuePasteboard.markerTypes {
            XCTAssertTrue(types.contains(marker), "missing \(marker.rawValue)")
        }
        XCTAssertTrue(board.ownsClipboard)
    }

    func testDoesNotCountAnythingUntilTheDataIsRead() async throws {
        place("a")
        _ = pasteboard.types
        try await settle()
        XCTAssertEqual(pastes, 0)
    }

    func testReadingTheDataCountsAsOnePaste() async throws {
        place("a")
        pressPaste()
        XCTAssertEqual(pasteboard.string(forType: .string), "a")
        // The same paste asking for a second type is still one paste.
        XCTAssertNotNil(pasteboard.data(forType: .rtf))
        try await settle()
        XCTAssertEqual(pastes, 1)
        XCTAssertEqual(replaces, 0)
    }

    func testEachPlacementCountsOnce() async throws {
        place("a")
        pressPaste()
        _ = pasteboard.string(forType: .string)
        try await settle()
        place("b")
        pressPaste()
        XCTAssertEqual(pasteboard.string(forType: .string), "b")
        try await settle()
        XCTAssertEqual(pastes, 2)
    }

    func testAFileGroupSuppliesEachURLAndAdvancesOnlyOnce() async throws {
        /// Two files with the same name must still provide distinct URLs.
        let urls = [URL(fileURLWithPath: "/tmp/A/file"), URL(fileURLWithPath: "/tmp/B/file")]
        XCTAssertTrue(pasteboard.writeObjects(urls as [NSURL]))
        /// Queue the same model that the history monitor would have saved.
        let files = try XCTUnwrap(FileClip(pasteboard: pasteboard))
        /// The queue uses the same pasteboard representations as ordinary restores.
        let item = ClipboardItem(contentType: .fileURL, rawData: files.rawData, textContent: files.names, contentHash: "group")
        board.place(PasteService().contents(for: item, asPlainText: false))
        pressPaste()
        /// Read out of order to verify promises are bound to individual files.
        let placed = try XCTUnwrap(pasteboard.pasteboardItems)
        XCTAssertEqual(placed.count, urls.count)
        for (file, url) in zip(placed, urls).reversed() {
            XCTAssertEqual(file.string(forType: .fileURL), url.absoluteString)
            XCTAssertTrue(file.types.contains(OwnPasteboardWrite.type))
        }
        try await settle()
        XCTAssertEqual(pastes, 1)
        XCTAssertEqual(replaces, 0)
    }

    func testAReadRightAfterAnAppActivatesPutsTheItemBackInstead() async throws {
        place("a")
        // Even with a key just pressed, such as the Tab of ⌘Tab.
        pressPaste()
        board.noteActivation()
        _ = pasteboard.string(forType: .string)
        try await settle()
        XCTAssertEqual(pastes, 0)
        XCTAssertEqual(replaces, 1)
    }

    func testReplacingBeforeTheDelayCancelsThePendingPaste() async throws {
        place("a")
        pressPaste()
        _ = pasteboard.string(forType: .string)
        place("b")
        try await settle()
        XCTAssertEqual(pastes, 0)
    }

    func testResetStopsCounting() async throws {
        place("a")
        board.reset()
        _ = pasteboard.data(forType: .string)
        try await settle()
        XCTAssertEqual(pastes, 0)
        XCTAssertFalse(board.ownsClipboard)
    }

    // MARK: - Reads that aren't pastes (#78)

    func testAReadWithoutAKeyPutsTheItemBackInstead() async throws {
        place("a")
        XCTAssertEqual(pasteboard.string(forType: .string), "a")
        try await settle()
        XCTAssertEqual(pastes, 0)
        XCTAssertEqual(replaces, 1)
    }

    func testTheCopyThatQueuedTheItemIsNotItsPaste() async throws {
        // ⌘C, then the item goes on the clipboard, then another app reads it.
        keyboard = .init(lastKeyDown: Date(), commandHeld: true)
        try await Task.sleep(for: .milliseconds(5))
        place("a")
        _ = pasteboard.string(forType: .string)
        try await settle()
        XCTAssertEqual(pastes, 0)
        XCTAssertEqual(replaces, 1)
    }

    func testOnlyAPasteShortcutRightAfterThePlacementCounts() {
        let placed = Date(timeIntervalSince1970: 1_000)
        func read(keyAt: TimeInterval, command: Bool, at: TimeInterval) -> Bool {
            ClipQueuePasteboard.isPaste(
                keyboard: .init(lastKeyDown: placed + keyAt, commandHeld: command),
                placedAt: placed,
                now: placed + at
            )
        }
        XCTAssertTrue(read(keyAt: 2, command: true, at: 2.02), "⌘V")
        XCTAssertTrue(read(keyAt: 2, command: false, at: 2.03), "⌘V sent by another app, Command already up")
        XCTAssertFalse(read(keyAt: -0.1, command: true, at: 0.05), "the ⌘C that copied it")
        XCTAssertFalse(read(keyAt: 2, command: false, at: 2.3), "typing")
        XCTAssertFalse(read(keyAt: 2, command: true, at: 3.5), "long after the key")
        XCTAssertFalse(read(keyAt: -50, command: false, at: 5), "no key at all")
    }

    func testTheItemGoesBackSoonAfterAReadThatWasNotAPaste() async throws {
        place("a")
        _ = pasteboard.string(forType: .string)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(replaces, 1)
    }

    /// Error raised when expected replace callbacks do not arrive before the timeout.
    private struct ReplaceTimeoutError: Error {}

    /// Collects `count` timestamps from `stream`, throwing if `timeout` elapses first.
    /// - Parameters:
    ///   - stream: Event stream emitting a timestamp for each replace callback.
    ///   - count: Number of replace callbacks to wait for.
    ///   - timeout: Maximum wait duration before aborting.
    private func collectReplaceTimestamps(
        from stream: AsyncStream<ContinuousClock.Instant>,
        count: Int,
        timeout: Duration
    ) async throws -> [ContinuousClock.Instant] {
        try await withThrowingTaskGroup(of: [ContinuousClock.Instant].self) { group in
            group.addTask {
                /// Accumulated callback timestamps in arrival order.
                var results: [ContinuousClock.Instant] = []
                for await instant in stream {
                    results.append(instant)
                    if results.count == count { break }
                }
                return results
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw ReplaceTimeoutError()
            }
            guard let results = try await group.next() else {
                throw ReplaceTimeoutError()
            }
            group.cancelAll()
            return results
        }
    }

    func testReadsRightAfterPuttingTheItemBackWaitLonger() async throws {
        XCTAssertEqual(ClipQueuePasteboard.replaceDelay(streak: 0), .milliseconds(100))
        XCTAssertEqual(ClipQueuePasteboard.replaceDelay(streak: 2), .milliseconds(400))
        XCTAssertEqual(ClipQueuePasteboard.replaceDelay(streak: 9), .seconds(2))

        // Wait on each `onReplace` callback instead of asserting against a fixed
        // wall-clock sleep from t0, so a CI runner stall during an earlier sleep
        // cannot race with later chained delays.
        /// Event stream emitting a monotonic timestamp on each replace callback.
        let (stream, continuation) = AsyncStream<ContinuousClock.Instant>.makeStream()
        /// Monotonic clock measuring intervals between consecutive replaces.
        let clock = ContinuousClock()
        defer { continuation.finish() }

        board.onReplace = { [unowned self] in
            replaces += 1
            continuation.yield(clock.now)
            place("a")
            if replaces < 3 { _ = pasteboard.string(forType: .string) }
        }
        place("a")
        _ = pasteboard.string(forType: .string)

        /// Timestamps recorded for the first three replace callbacks.
        let timestamps = try await collectReplaceTimestamps(from: stream, count: 3, timeout: .seconds(5))
        XCTAssertEqual(replaces, 3)
        // Streak 0 -> 100ms, streak 1 -> 200ms, streak 2 -> 400ms; verifying the
        // interval floors proves backoff escalated without flaking on slow runners.
        XCTAssertGreaterThanOrEqual(timestamps[1] - timestamps[0], .milliseconds(150))
        XCTAssertGreaterThanOrEqual(timestamps[2] - timestamps[1], .milliseconds(350))
    }

    func testACopyOfTheItemPutBackStillCountsAsTheQueueItem() {
        place("a")
        let copy = NSPasteboardItem()
        copy.setString("a", forType: .string)
        for type in ClipQueuePasteboard.markerTypes { copy.setData(Data(), forType: type) }
        pasteboard.clearContents()
        pasteboard.writeObjects([copy])
        XCTAssertFalse(board.ownsClipboard)
        XCTAssertTrue(board.holdsQueueItem)

        pasteboard.clearContents()
        pasteboard.setString("copied", forType: .string)
        XCTAssertFalse(board.holdsQueueItem)
    }
}
