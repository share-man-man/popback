import CoreGraphics
import Foundation
import Testing

/// Verifies card-anchored popover positioning, screen clamping, sliding pointer alignment,
/// coordinate conversion, and backdrop card hit-testing in `QuickLookPlacement`.
struct QuickLookPlacementTests {
    /// Standard 1440×875 screen overlay canvas used across geometry assertions.
    private let canvas = CGSize(width: 1440, height: 875)
    /// Full-width bottom history panel occupying the lower 320pt of the overlay canvas.
    private let panelRect = CGRect(x: 0, y: 555, width: 1440, height: 320)

    @Test("Centers popover directly above a middle card with tight vertical gap")
    func anchorsAboveMiddleCard() {
        /// Second-to-middle card positioned well clear of both screen edges.
        let cardRect = CGRect(x: 560, y: 607, width: 220, height: 252)
        /// Compact color popover preferred dimensions.
        let preferred = CGSize(width: 390, height: 370)

        /// Computed placement directly above `cardRect`.
        let placement = QuickLookPlacement.compute(
            canvasSize: canvas,
            panelRect: panelRect,
            cardRect: cardRect,
            preferredSize: preferred
        )

        #expect(placement.showsPointer == true)
        #expect(placement.spotlightRect == cardRect)
        #expect(abs(placement.bubbleFrame.midX - cardRect.midX) <= 1)
        #expect(abs(placement.pointerTipPoint.x - cardRect.midX) <= 1)
        #expect(abs(placement.pointerTipPoint.y - (cardRect.minY - QuickLookPlacement.Metrics.standard.cardAnchorGap)) <= 1)
        #expect(placement.bubbleFrame.maxY < cardRect.minY)
    }

    @Test("Clamps popover inside left screen edge while sliding pointer onto leftmost card")
    func clampsLeftEdgeAndSlidesPointer() {
        /// Leftmost card near the screen margin.
        let leftCard = CGRect(x: 16, y: 607, width: 200, height: 252)
        /// Wide text/code preview that would overflow left if centered over `leftCard`.
        let preferred = CGSize(width: 720, height: 420)

        /// Computed placement clamped to the left edge with an off-center pointer.
        let placement = QuickLookPlacement.compute(
            canvasSize: canvas,
            panelRect: panelRect,
            cardRect: leftCard,
            preferredSize: preferred
        )

        #expect(placement.bubbleFrame.minX == QuickLookPlacement.Metrics.standard.screenEdgeMargin)
        #expect(placement.showsPointer == true)
        #expect(abs(placement.pointerTipPoint.x - leftCard.midX) <= 1)
        #expect(placement.pointerCenterX < placement.bubbleFrame.width / 2)
    }

    @Test("Clamps popover inside right screen edge while sliding pointer onto rightmost card")
    func clampsRightEdgeAndSlidesPointer() {
        /// Rightmost card near the right screen edge.
        let rightCard = CGRect(x: 1220, y: 607, width: 204, height: 252)
        /// Wide File Group split-pane previewer.
        let preferred = CGSize(width: 860, height: 500)

        /// Computed placement clamped to the right edge with pointer shifted rightward.
        let placement = QuickLookPlacement.compute(
            canvasSize: canvas,
            panelRect: panelRect,
            cardRect: rightCard,
            preferredSize: preferred
        )

        #expect(placement.bubbleFrame.maxX == canvas.width - QuickLookPlacement.Metrics.standard.screenEdgeMargin)
        #expect(abs(placement.pointerTipPoint.x - rightCard.midX) <= 1)
        #expect(placement.pointerCenterX > placement.bubbleFrame.width / 2)
    }

    @Test("Clips partially off-screen card to panel viewport before anchoring pointer")
    func clipsPartiallyOffscreenCard() {
        /// Card half scrolled past the right edge of the panel viewport.
        let partialCard = CGRect(x: 1360, y: 607, width: 220, height: 252)
        /// Expected visible intersection inside `panelRect`.
        let expectedVisible = CGRect(x: 1360, y: 607, width: 80, height: 252)

        /// Computed placement anchoring on the visible slice rather than off-screen coordinates.
        let placement = QuickLookPlacement.compute(
            canvasSize: canvas,
            panelRect: panelRect,
            cardRect: partialCard,
            preferredSize: CGSize(width: 480, height: 320)
        )

        #expect(placement.spotlightRect == expectedVisible)
        #expect(placement.pointerTipPoint.x <= panelRect.maxX)
        #expect(placement.bubbleFrame.maxX <= canvas.width - QuickLookPlacement.Metrics.standard.screenEdgeMargin)
    }

    @Test("Falls back cleanly to panel center without pointer when card anchor is missing")
    func fallsBackWithoutCardRect() {
        /// Placement when no live card rect is available yet.
        let placement = QuickLookPlacement.compute(
            canvasSize: canvas,
            panelRect: panelRect,
            cardRect: nil,
            preferredSize: CGSize(width: 520, height: 340)
        )

        #expect(placement.showsPointer == false)
        #expect(placement.spotlightRect == nil)
        #expect(abs(placement.bubbleFrame.midX - panelRect.midX) <= 1)
        #expect(placement.bubbleFrame.minY >= QuickLookPlacement.Metrics.standard.screenEdgeMargin)
    }

    @Test("Converts AppKit screen panel frame and SwiftUI card frame into overlay coordinates")
    func convertsAppKitAndPanelCoordinates() {
        /// Secondary display shifted horizontally and vertically with bottom-left AppKit origin.
        let screenFrame = CGRect(x: 1440, y: 60, width: 1920, height: 1020)
        /// Narrower 80% centered visible panel sitting on the bottom of `screenFrame`.
        let visiblePanelFrame = CGRect(x: 1440 + 192, y: 60, width: 1536, height: 320)
        /// Card frame measured inside `HistoryPanelView` top-down space.
        let cardInPanel = CGRect(x: 240, y: 52, width: 220, height: 252)

        /// Panel rect converted to top-down overlay space.
        let convertedPanel = QuickLookPlacement.panelRectInOverlay(
            visiblePanelFrame: visiblePanelFrame,
            screenFrame: screenFrame
        )
        /// Card rect converted to top-down overlay space.
        let convertedCard = QuickLookPlacement.cardRectInOverlay(
            cardFrameInPanel: cardInPanel,
            panelRect: convertedPanel
        )

        #expect(convertedPanel == CGRect(x: 192, y: 700, width: 1536, height: 320))
        #expect(convertedCard == CGRect(x: 432, y: 752, width: 220, height: 252))
    }

    @Test("Hit-tests visible cards in the panel shelf while ignoring clicks outside cards")
    func hitTestsVisibleCards() {
        /// Two sample card IDs arranged side by side.
        let firstID = UUID()
        let secondID = UUID()
        /// Card frames measured inside `HistoryPanelView`.
        let frames: [UUID: CGRect] = [
            firstID: CGRect(x: 16, y: 52, width: 220, height: 252),
            secondID: CGRect(x: 248, y: 52, width: 220, height: 252),
        ]

        #expect(QuickLookPlacement.hitTestCard(at: CGPoint(x: 300, y: 650), cardFramesInPanel: frames, panelRect: panelRect) == secondID)
        #expect(QuickLookPlacement.hitTestCard(at: CGPoint(x: 100, y: 650), cardFramesInPanel: frames, panelRect: panelRect) == firstID)
        // Click on the navigation bar above the cards returns nil.
        #expect(QuickLookPlacement.hitTestCard(at: CGPoint(x: 300, y: 575), cardFramesInPanel: frames, panelRect: panelRect) == nil)
        // Click on the desktop above the panel returns nil.
        #expect(QuickLookPlacement.hitTestCard(at: CGPoint(x: 300, y: 200), cardFramesInPanel: frames, panelRect: panelRect) == nil)
    }
}
