// Verifies leading-edge scroll reset tracking across closed/open panel captures and synchronous NSScrollView origin resets.
import AppKit
import XCTest

@MainActor
final class HistoryScrollResetTrackerTests: XCTestCase {

    func testReopeningWithoutNewCopiesKeepsScrollPositionIntact() {
        /// Fresh tracker with no background copies.
        var tracker = HistoryScrollResetTracker()
        XCTAssertFalse(tracker.hasPendingReset)
        XCTAssertEqual(tracker.generation, 0)
        XCTAssertFalse(tracker.consumeForPresentation())
        XCTAssertEqual(tracker.generation, 0)
    }

    func testCapturesWhileClosedAdvanceGenerationOnceOnNextPresentation() {
        /// Tracker observing multiple copies while the panel is hidden.
        var tracker = HistoryScrollResetTracker()

        tracker.recordCapture(isPanelActivelyPresented: false)
        tracker.recordCapture(isPanelActivelyPresented: false)
        XCTAssertTrue(tracker.hasPendingReset)

        // First reopen consumes the reset and bumps `generation` once.
        XCTAssertTrue(tracker.consumeForPresentation())
        XCTAssertEqual(tracker.generation, 1)
        XCTAssertFalse(tracker.hasPendingReset)

        // Subsequent reopen with no intervening copies keeps the user's new scroll position.
        XCTAssertFalse(tracker.consumeForPresentation())
        XCTAssertEqual(tracker.generation, 1)
    }

    func testCaptureWhilePanelActivelyVisibleDoesNotScheduleReset() {
        /// Tracker receiving a copy while the user is actively browsing the open panel.
        var tracker = HistoryScrollResetTracker()

        tracker.recordCapture(isPanelActivelyPresented: true)
        XCTAssertFalse(tracker.hasPendingReset)
        XCTAssertFalse(tracker.consumeForPresentation())
        XCTAssertEqual(tracker.generation, 0)
    }

    func testExplicitResetAfterPasteSchedulesLeadingSnapOnNextOpen() {
        /// Tracker notified of a state-resetting dismissal (such as pasting a card).
        var tracker = HistoryScrollResetTracker()

        tracker.requestResetOnNextPresentation()
        XCTAssertTrue(tracker.hasPendingReset)
        XCTAssertTrue(tracker.consumeForPresentation())
        XCTAssertEqual(tracker.generation, 1)
    }

    func testSearchStateSnapSelectionToLeadingSuppressesAnimationOnlyWhenIndexMoves() {
        /// Search state simulating arrow-key navigation to card #18 before closing.
        let searchState = SearchState()
        searchState.selectedIndex = 18

        searchState.snapSelectionToLeading()
        XCTAssertEqual(searchState.selectedIndex, 0)
        XCTAssertTrue(searchState.consumeInstantScrollReset())
        // Consuming once clears the suppression flag so subsequent arrow keys animate normally.
        XCTAssertFalse(searchState.consumeInstantScrollReset())

        // Wheel-scrolled case where `selectedIndex` was already 0: must not leave a stale flag armed.
        searchState.snapSelectionToLeading()
        XCTAssertEqual(searchState.selectedIndex, 0)
        XCTAssertFalse(searchState.consumeInstantScrollReset())
    }

    func testSnapToLeadingEdgeSynchronouslyResetsHorizontalNSScrollViewOffset() {
        /// Backing horizontal scroll view simulating a shelf scrolled 1,840pt to the right.
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 260))
        /// Wide document view representing dozens of horizontal cards.
        let documentView = NSView(frame: NSRect(x: 0, y: 0, width: 5000, height: 260))
        scrollView.documentView = documentView

        scrollView.contentView.scroll(to: NSPoint(x: 1840, y: 12))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        XCTAssertEqual(scrollView.contentView.bounds.origin.x, 1840)

        HistoryScrollResetTracker.snapToLeadingEdge(scrollView)
        XCTAssertEqual(scrollView.contentView.bounds.origin.x, 0)
        XCTAssertEqual(scrollView.contentView.bounds.origin.y, 12)
    }

    func testLeadingScrollVisibilityThresholdIgnoresRestingAndBounceJitter() {
        // Resting at start or elastic bounce to the right (positive minX) hides the button.
        XCTAssertFalse(DesignTokens.Grid.isScrolledPastLeading(contentMinX: 0))
        XCTAssertFalse(DesignTokens.Grid.isScrolledPastLeading(contentMinX: 8))
        // Sub-threshold drift up to exactly `-scrollToLeadingThreshold` stays hidden.
        XCTAssertFalse(DesignTokens.Grid.isScrolledPastLeading(contentMinX: -DesignTokens.Grid.scrollToLeadingThreshold))
        // Scrolling further right reveals the left-edge return semicircle.
        XCTAssertTrue(DesignTokens.Grid.isScrolledPastLeading(contentMinX: -(DesignTokens.Grid.scrollToLeadingThreshold + 0.5)))
        XCTAssertTrue(DesignTokens.Grid.isScrolledPastLeading(contentMinX: -320))
    }

    func testEdgeScrollButtonMovesSelectionToZeroAndSuppressesDuplicateObserverScroll() {
        /// Search state with keyboard focus parked on a distant card.
        let searchState = SearchState()
        searchState.selectedIndex = 12

        searchState.selectLeadingForEdgeScrollButton()
        XCTAssertEqual(searchState.selectedIndex, 0)
        XCTAssertTrue(searchState.consumeExternalLeadingScroll())
        XCTAssertFalse(searchState.consumeExternalLeadingScroll())

        // Clicking when `selectedIndex` was already 0 (trackpad/wheel scroll) leaves no stale flag armed.
        searchState.selectLeadingForEdgeScrollButton()
        XCTAssertEqual(searchState.selectedIndex, 0)
        XCTAssertFalse(searchState.consumeExternalLeadingScroll())
    }
}
