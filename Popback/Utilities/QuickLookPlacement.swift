import CoreGraphics
import Foundation

/// Pure layout calculator anchoring the Quick Look popover directly above the previewed card.
struct QuickLookPlacement: Equatable, Sendable {
    /// Metrics controlling margins, vertical clearance, and pointer constraints.
    struct Metrics: Equatable, Sendable {
        /// Minimum clearance from the screen's top, left, and right edges.
        let screenEdgeMargin: CGFloat
        /// Vertical clearance between the pointer tip and the card's top border.
        let cardAnchorGap: CGFloat
        /// Width of the downward speech-bubble pointer base.
        let pointerWidth: CGFloat
        /// Height of the downward speech-bubble pointer triangle.
        let pointerHeight: CGFloat
        /// Minimum horizontal inset between the bubble's side edge and the pointer's base edge.
        let pointerEdgeInset: CGFloat
        /// Minimum allowed bubble width.
        let minBubbleWidth: CGFloat
        /// Minimum allowed bubble height.
        let minBubbleHeight: CGFloat
        /// Fallback card-row top inset inside the panel when no live card rect is available yet.
        let fallbackCardTopInset: CGFloat

        /// Standard Quick Look metrics sourced from `DesignTokens`.
        static let standard = Metrics(
            screenEdgeMargin: DesignTokens.QuickLook.screenEdgeMargin,
            cardAnchorGap: DesignTokens.QuickLook.cardAnchorGap,
            pointerWidth: DesignTokens.QuickLook.pointerWidth,
            pointerHeight: DesignTokens.QuickLook.pointerHeight,
            pointerEdgeInset: DesignTokens.QuickLook.pointerEdgeInset,
            minBubbleWidth: DesignTokens.QuickLook.minBubbleWidth,
            minBubbleHeight: DesignTokens.QuickLook.minBubbleHeight,
            fallbackCardTopInset: DesignTokens.Nav.height + DesignTokens.Grid.topPadding
        )
    }

    /// Positioned rectangle of the bubble body (excluding the downward pointer) in overlay top-down coordinates.
    let bubbleFrame: CGRect
    /// Horizontal center of the downward pointer measured from `bubbleFrame.minX`.
    let pointerCenterX: CGFloat
    /// Tip point of the downward pointer in overlay top-down coordinates.
    let pointerTipPoint: CGPoint
    /// Whether the downward pointer should be rendered pointing to a known card anchor.
    let showsPointer: Bool
    /// Visible portion of the anchored card inside the panel, used for backdrop spotlighting.
    let spotlightRect: CGRect?

    /// Total frame enclosing both the bubble body and its downward pointer when visible.
    var totalFrame: CGRect {
        /// Vertical space occupied by the pointer below the bubble body.
        let extraHeight = showsPointer ? max(0, pointerTipPoint.y - bubbleFrame.maxY) : 0
        return CGRect(
            x: bubbleFrame.minX,
            y: bubbleFrame.minY,
            width: bubbleFrame.width,
            height: bubbleFrame.height + extraHeight
        )
    }

    /// Converts an AppKit bottom-left visible panel rectangle into SwiftUI top-down overlay coordinates.
    /// - Parameters:
    ///   - visiblePanelFrame: Visible history panel frame in AppKit screen coordinates.
    ///   - screenFrame: Host screen `visibleFrame` covered by `ClipboardQuickLookPanel`.
    /// - Returns: The panel frame in top-down overlay coordinates relative to `screenFrame`.
    static func panelRectInOverlay(visiblePanelFrame: CGRect, screenFrame: CGRect) -> CGRect {
        /// Horizontal offset of the visible panel from the overlay's left edge.
        let originX = visiblePanelFrame.minX - screenFrame.minX
        /// Vertical offset of the visible panel's top edge from the overlay's top edge.
        let originY = screenFrame.maxY - visiblePanelFrame.maxY
        return CGRect(
            x: originX,
            y: originY,
            width: visiblePanelFrame.width,
            height: visiblePanelFrame.height
        )
    }

    /// Converts a card frame measured in `HistoryPanelView` coordinates into overlay top-down coordinates.
    /// - Parameters:
    ///   - cardFrameInPanel: Card frame measured relative to `HistoryPanelView`'s top-left origin.
    ///   - panelRect: Visible history panel frame in overlay top-down coordinates.
    /// - Returns: The card frame in overlay top-down coordinates.
    static func cardRectInOverlay(cardFrameInPanel: CGRect, panelRect: CGRect) -> CGRect {
        CGRect(
            x: panelRect.minX + cardFrameInPanel.minX,
            y: panelRect.minY + cardFrameInPanel.minY,
            width: cardFrameInPanel.width,
            height: cardFrameInPanel.height
        )
    }

    /// Computes the maximum bubble dimensions that fit cleanly above the target card or panel.
    /// - Parameters:
    ///   - canvasSize: Size of the Quick Look overlay canvas.
    ///   - panelRect: Visible history panel frame in overlay top-down coordinates.
    ///   - cardRect: Optional anchored card frame in overlay top-down coordinates.
    ///   - metrics: Spacing and margin constraints.
    /// - Returns: Maximum `(width, height)` available for the bubble body.
    static func maxBubbleSize(
        canvasSize: CGSize,
        panelRect: CGRect,
        cardRect: CGRect?,
        metrics: Metrics = .standard
    ) -> CGSize {
        /// Usable width inside the left and right screen margins.
        let usableWidth = max(metrics.minBubbleWidth, canvasSize.width - metrics.screenEdgeMargin * 2)
        /// Cap width to the design ceiling so previews stay readable on ultrawide monitors.
        let maxWidth = min(usableWidth, DesignTokens.QuickLook.maxBubbleWidth)

        /// Top edge of the anchored card, or the fallback card-row top inside the panel.
        let anchorTopY = cardRect?.minY ?? (panelRect.minY + metrics.fallbackCardTopInset)
        /// Pointer height reserved only when anchored directly to a card.
        let reservedPointerHeight = cardRect == nil ? 0 : metrics.pointerHeight
        /// Bottom edge available for the bubble body above the card and pointer.
        let bubbleBottomY = anchorTopY - metrics.cardAnchorGap - reservedPointerHeight
        /// Usable vertical space from the top screen margin down to `bubbleBottomY`.
        let usableHeight = max(metrics.minBubbleHeight, bubbleBottomY - metrics.screenEdgeMargin)
        /// Cap height to the design ceiling so previews remain compact and focused.
        let maxHeight = min(usableHeight, DesignTokens.QuickLook.maxBubbleHeight)

        return CGSize(width: maxWidth, height: maxHeight)
    }

    /// Computes the anchored popover geometry directly above `cardRect`, clamping within the screen
    /// while sliding the downward pointer along the bottom edge to stay locked onto the card's center.
    /// - Parameters:
    ///   - canvasSize: Size of the Quick Look overlay canvas.
    ///   - panelRect: Visible history panel frame in overlay top-down coordinates.
    ///   - cardRect: Optional anchored card frame in overlay top-down coordinates.
    ///   - preferredSize: Previewer's preferred bubble body size before screen clamping.
    ///   - metrics: Spacing, margin, and pointer constraints.
    /// - Returns: Resolved `QuickLookPlacement` for rendering the bubble, pointer, and spotlight.
    static func compute(
        canvasSize: CGSize,
        panelRect: CGRect,
        cardRect: CGRect?,
        preferredSize: CGSize,
        metrics: Metrics = .standard
    ) -> QuickLookPlacement {
        /// Screen-bounded maximum size available above the anchor.
        let maxSize = maxBubbleSize(
            canvasSize: canvasSize,
            panelRect: panelRect,
            cardRect: cardRect,
            metrics: metrics
        )
        /// Final bubble width clamped between the floor and available screen space.
        let bubbleWidth = min(max(preferredSize.width, metrics.minBubbleWidth), maxSize.width)
        /// Final bubble height clamped between the floor and available screen space.
        let bubbleHeight = min(max(preferredSize.height, metrics.minBubbleHeight), maxSize.height)

        /// Visible slice of the target card clipped to the history panel bounds.
        let visibleCardRect: CGRect? = cardRect.flatMap { rect in
            /// Intersection between the card and the panel viewport.
            let clipped = rect.intersection(panelRect)
            return (!clipped.isNull && clipped.width > 1 && clipped.height > 1) ? clipped : nil
        }

        /// Whether we have a valid visible card anchor to point at.
        let hasAnchor = visibleCardRect != nil
        /// Target horizontal anchor point (the visible card's midpoint, or panel center fallback).
        let anchorX = visibleCardRect?.midX ?? panelRect.midX
        /// Target vertical top edge (the visible card's top, or fallback card-row top).
        let anchorTopY = visibleCardRect?.minY ?? (panelRect.minY + metrics.fallbackCardTopInset)

        /// Leftmost legal bubble X respecting the screen margin.
        let minBubbleX = metrics.screenEdgeMargin
        /// Rightmost legal bubble X respecting the screen margin.
        let maxBubbleX = max(minBubbleX, canvasSize.width - metrics.screenEdgeMargin - bubbleWidth)
        /// Ideal centered bubble X directly over the card.
        let idealBubbleX = anchorX - bubbleWidth / 2
        /// Clamped bubble X keeping the entire popover inside the screen.
        let bubbleX = min(max(idealBubbleX, minBubbleX), maxBubbleX).rounded()

        /// Vertical clearance occupied by the downward pointer.
        let activePointerHeight = hasAnchor ? metrics.pointerHeight : 0
        /// Vertical tip position just above the card's top border.
        let pointerTipY = anchorTopY - metrics.cardAnchorGap
        /// Bottom edge of the bubble body directly above the pointer.
        let bubbleBottomY = pointerTipY - activePointerHeight
        /// Top edge of the bubble body, clamped so it never clips above the top screen margin.
        let bubbleY = max(metrics.screenEdgeMargin, bubbleBottomY - bubbleHeight).rounded()

        /// Final rectangle of the bubble body in overlay coordinates.
        let bubbleFrame = CGRect(x: bubbleX, y: bubbleY, width: bubbleWidth.rounded(), height: bubbleHeight.rounded())

        /// Minimum legal pointer center X measured from `bubbleFrame.minX`.
        let minPointerX = min(bubbleFrame.width / 2, metrics.pointerEdgeInset + metrics.pointerWidth / 2)
        /// Maximum legal pointer center X measured from `bubbleFrame.minX`.
        let maxPointerX = max(bubbleFrame.width / 2, bubbleFrame.width - metrics.pointerEdgeInset - metrics.pointerWidth / 2)
        /// Desired pointer center X directly aligned with `anchorX`.
        let desiredPointerX = anchorX - bubbleFrame.minX
        /// Clamped pointer center X staying clear of the bubble's rounded bottom corners.
        let pointerCenterX = min(max(desiredPointerX, minPointerX), maxPointerX)

        /// Absolute tip coordinates of the downward pointer in overlay coordinates.
        let pointerTipPoint = CGPoint(
            x: bubbleFrame.minX + pointerCenterX,
            y: bubbleFrame.maxY + activePointerHeight
        )

        return QuickLookPlacement(
            bubbleFrame: bubbleFrame,
            pointerCenterX: pointerCenterX,
            pointerTipPoint: pointerTipPoint,
            showsPointer: hasAnchor,
            spotlightRect: visibleCardRect
        )
    }

    /// Finds the visible card under `point` (in overlay coordinates) inside the history panel.
    /// - Parameters:
    ///   - point: Tap location in overlay top-down coordinates.
    ///   - cardFramesInPanel: Live card frames keyed by `ClipboardItem.id` in `HistoryPanelView` coordinates.
    ///   - panelRect: Visible history panel frame in overlay top-down coordinates.
    /// - Returns: The matching item ID if the tap landed on a visible card inside `panelRect`, else `nil`.
    static func hitTestCard(
        at point: CGPoint,
        cardFramesInPanel: [UUID: CGRect],
        panelRect: CGRect
    ) -> UUID? {
        guard panelRect.contains(point) else { return nil }
        for (itemID, panelCardFrame) in cardFramesInPanel {
            /// Card frame translated into overlay coordinates and clipped to the panel viewport.
            let visibleRect = cardRectInOverlay(cardFrameInPanel: panelCardFrame, panelRect: panelRect)
                .intersection(panelRect)
            if !visibleRect.isNull, visibleRect.contains(point) {
                return itemID
            }
        }
        return nil
    }
}
