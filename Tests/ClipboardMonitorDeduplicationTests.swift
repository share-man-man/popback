// Verifies adjacent-only deduplication, RTF/HTML normalization, and pasteboard settle debouncing.
import AppKit
import SwiftData
import XCTest

@MainActor
final class ClipboardMonitorDeduplicationTests: XCTestCase {
    /// Isolated preferences suite name for each test run.
    private var suiteName: String!
    /// Isolated `UserDefaults` domain used by `ClipboardMonitor`.
    private var defaults: UserDefaults!
    /// Dedicated named pasteboard so tests never touch `NSPasteboard.general`.
    private var pasteboard: NSPasteboard!
    /// In-memory SwiftData container isolated from user storage.
    private var container: ModelContainer!
    /// Mutable simulated frontmost application read by the monitor.
    private var activeApp: ClipboardSourceApp?

    /// Simulated Apple Notes attribution matching the rich-text duplication scenario.
    private let notesApp = ClipboardSourceApp(localizedName: "Notes", bundleIdentifier: "com.apple.Notes")
    /// Simulated Safari attribution for cross-app filter checks.
    private let safariApp = ClipboardSourceApp(localizedName: "Safari", bundleIdentifier: "com.apple.Safari")

    override func setUp() async throws {
        suiteName = "PopbackTests.Deduplication.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        pasteboard = .withUniqueName()
        /// Full persistence schema matching the production store.
        let schema = Schema([
            ClipboardItem.self,
            Pinboard.self,
            PinboardEntry.self,
            ExcludedApp.self,
        ])
        /// In-memory store configuration preventing disk side effects.
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: schema, configurations: [config])
        activeApp = notesApp
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        pasteboard.releaseGlobally()
        container = nil
    }

    // MARK: - Helpers

    /// Builds an isolated monitor bound to the in-memory `ModelContext`.
    /// - Parameter settleDelay: Pasteboard stabilization delay; `.zero` runs synchronously in tests.
    /// - Returns: Configured `ClipboardMonitor` ready for manual `poll()` calls.
    private func makeMonitor(settleDelay: Duration = .zero) -> ClipboardMonitor {
        /// Isolated monitor instance with audio muted.
        let monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            defaults: defaults,
            settleDelay: settleDelay,
            playsCopySound: false,
            sourceAppProvider: { [weak self] in self?.activeApp }
        )
        monitor.bind(modelContext: container.mainContext)
        return monitor
    }

    /// Fetches all persisted history items sorted newest-first, matching `CardGridView`.
    /// - Returns: Ordered array of `ClipboardItem` records.
    private func fetchHistoryNewestFirst() throws -> [ClipboardItem] {
        /// Newest-first sort descriptor identical to the history panel query.
        let descriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\.copiedAt, order: .reverse)]
        )
        return try container.mainContext.fetch(descriptor)
    }

    /// Writes plain text onto the isolated test pasteboard.
    /// - Parameter text: UTF-8 text to publish.
    private func writePlainText(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Serializes an `NSAttributedString` as RTF and publishes both `.rtf` and `.string` onto the test pasteboard.
    /// - Parameter attributed: Styled string to export as RTF.
    /// - Returns: Raw RTF bytes written to the pasteboard.
    @discardableResult
    private func writeRichText(_ attributed: NSAttributedString) throws -> Data {
        /// Full character range of the attributed string.
        let range = NSRange(location: 0, length: attributed.length)
        /// Encoded RTF payload produced by AppKit.
        let rtfData = try attributed.data(
            from: range,
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        pasteboard.clearContents()
        pasteboard.setString(attributed.string, forType: .string)
        pasteboard.setData(rtfData, forType: .rtf)
        return rtfData
    }

    // MARK: - Tests

    func testConsecutiveIdenticalCopiesCoalesceEvenAfterTenSecondsAndNotifyClipQueue() throws {
        /// Synchronous monitor under test.
        let monitor = makeMonitor()
        /// Count of `onCapture` callbacks delivered to downstream consumers such as `ClipQueue`.
        var captureCount = 0
        monitor.onCapture = { _ in captureCount += 1 }

        writePlainText("和")
        monitor.poll()

        /// Initial history record created by the first copy.
        let firstPass = try fetchHistoryNewestFirst()
        XCTAssertEqual(firstPass.count, 1)
        let originalItem = try XCTUnwrap(firstPass.first)
        /// Backdated timestamp well past the legacy 10-second window.
        let oneMinuteAgo = Date().addingTimeInterval(-60)
        originalItem.copiedAt = oneMinuteAgo
        originalItem.userTitle = "Pinned Note"
        try container.mainContext.save()

        // Press ⌘C again on the same text 60 seconds later with no intervening copies.
        writePlainText("和")
        monitor.poll()

        /// Updated history records after the repeated copy.
        let secondPass = try fetchHistoryNewestFirst()
        XCTAssertEqual(secondPass.count, 1, "Repeated adjacent copies must coalesce into the newest card")
        XCTAssertEqual(secondPass.first?.id, originalItem.id)
        XCTAssertEqual(secondPass.first?.userTitle, "Pinned Note")
        XCTAssertGreaterThan(try XCTUnwrap(secondPass.first?.copiedAt), oneMinuteAgo)
        XCTAssertEqual(captureCount, 2, "Clip Queue must still receive every physical copy event")
    }

    func testNonAdjacentIdenticalCopyInsertsNewRecordInsteadOfDeduplicatingGlobally() throws {
        /// Synchronous monitor under test.
        let monitor = makeMonitor()

        writePlainText("First")
        monitor.poll()

        writePlainText("Intervening")
        monitor.poll()

        writePlainText("First")
        monitor.poll()

        /// Ordered history items after copying A -> B -> A.
        let items = try fetchHistoryNewestFirst()
        XCTAssertEqual(items.map(\.textContent), ["First", "Intervening", "First"])
    }

    func testAdjacentIdenticalCopyFromDifferentSourceAppPreservesBothRecords() throws {
        /// Synchronous monitor under test.
        let monitor = makeMonitor()

        activeApp = notesApp
        writePlainText("和")
        monitor.poll()

        activeApp = safariApp
        writePlainText("和")
        monitor.poll()

        /// Ordered history items across two distinct applications.
        let items = try fetchHistoryNewestFirst()
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.map(\.sourceAppBundleId), ["com.apple.Safari", "com.apple.Notes"])
    }

    func testRichTextWrapperChurnCoalescesWhileRealFormattingChangesInsertNewClip() throws {
        /// Synchronous monitor under test.
        let monitor = makeMonitor()

        /// First RTF variant using dynamic catalog `textColor`, CJK font family, and transient IME marker.
        let firstAttributed = NSMutableAttributedString(
            string: "和",
            attributes: [
                .font: NSFont(name: "PingFangSC-Regular", size: 14) ?? NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor.textColor,
            ]
        )
        firstAttributed.addAttribute(
            NSAttributedString.Key("NSMarkedClauseSegment"),
            value: 0,
            range: NSRange(location: 0, length: firstAttributed.length)
        )
        /// Raw RTF bytes from the first copy.
        let firstRTF = try writeRichText(firstAttributed)
        monitor.poll()

        /// Second RTF variant of the exact same visible character using explicit sRGB black and system font.
        let secondAttributed = NSAttributedString(
            string: "和",
            attributes: [
                .font: NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
            ]
        )
        /// Raw RTF bytes from the second copy (byte-distinct due to font/color table differences).
        let secondRTF = try writeRichText(secondAttributed)
        XCTAssertNotEqual(firstRTF, secondRTF, "Precondition: AppKit RTF serializations differ in raw bytes")
        monitor.poll()

        /// History after two consecutive rich-text copies with byte-level RTF churn.
        let afterChurn = try fetchHistoryNewestFirst()
        XCTAssertEqual(afterChurn.count, 1, "Byte-level RTF wrapper churn must coalesce into one rich-text clip")
        XCTAssertEqual(afterChurn.first?.rawData, secondRTF)

        /// Third RTF copy where the user intentionally changed the text color to red.
        let coloredAttributed = NSAttributedString(
            string: "和",
            attributes: [
                .font: NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor(srgbRed: 0.85, green: 0.15, blue: 0.15, alpha: 1),
            ]
        )
        try writeRichText(coloredAttributed)
        monitor.poll()

        /// History after a genuine visual formatting change.
        let afterStyleChange = try fetchHistoryNewestFirst()
        XCTAssertEqual(afterStyleChange.count, 2, "Intentional rich-text color/style changes must record a new clip")
    }

    func testHTMLVolatileAttributesCoalesceWhileLinkChangeInsertsNewClip() throws {
        /// Synchronous monitor under test.
        let monitor = makeMonitor()

        /// First HTML snippet containing clipboard markers and ephemeral attributes.
        let html1 = """
        <!--StartFragment--><div id="copy-101" data-pm-slice="1 1 []" data-token="aaa"><a href="https://example.com/a">和</a></div><!--EndFragment-->
        """
        pasteboard.clearContents()
        pasteboard.setString("和", forType: .string)
        pasteboard.setString(html1, forType: .html)
        monitor.poll()

        /// Second HTML snippet for the same selection with newly generated runtime IDs.
        let html2 = """
        <div id="copy-102" data-clipboard-uid="bbb" nonce="xyz"><a href="https://example.com/a">和</a></div>
        """
        pasteboard.clearContents()
        pasteboard.setString("和", forType: .string)
        pasteboard.setString(html2, forType: .html)
        monitor.poll()

        XCTAssertEqual(try fetchHistoryNewestFirst().count, 1)

        /// Third HTML snippet pointing to a different hyperlink target.
        let htmlWithNewLink = """
        <div id="copy-103"><a href="https://example.com/b">和</a></div>
        """
        pasteboard.clearContents()
        pasteboard.setString("和", forType: .string)
        pasteboard.setString(htmlWithNewLink, forType: .html)
        monitor.poll()

        XCTAssertEqual(try fetchHistoryNewestFirst().count, 2)
    }

    func testSettleWindowWaitsForMultiStepPasteboardWriteBeforeCapturing() async throws {
        /// Monitor configured with a short settle window to test staged pasteboard publishing.
        let monitor = makeMonitor(settleDelay: .milliseconds(35))

        // Step 1: Source app clears pasteboard and writes only plain text first.
        pasteboard.clearContents()
        pasteboard.setString("和", forType: .string)
        monitor.poll()

        // While settling, nothing has been committed yet.
        XCTAssertEqual(try fetchHistoryNewestFirst().count, 0)

        // Step 2: 10ms later, source app finishes publishing the rich-text representation.
        try await Task.sleep(for: .milliseconds(10))
        /// Styled string published in the second stage of the same copy operation.
        let styled = NSAttributedString(
            string: "和",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 15)]
        )
        /// Encoded RTF data appended to the active pasteboard item.
        let rtfData = try styled.data(
            from: NSRange(location: 0, length: styled.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        pasteboard.setData(rtfData, forType: .rtf)

        // Wait past the 35ms settle window so capture completes.
        try await Task.sleep(for: .milliseconds(55))

        /// Captured history items after the settle window finishes.
        let items = try fetchHistoryNewestFirst()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.contentType, .richText)
        XCTAssertEqual(items.first?.textContent, "和")
    }
}
