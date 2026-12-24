// Tracks whether the history card shelf should snap back to its leading edge on the next presentation
// and resets the backing AppKit NSScrollView synchronously without animation.
import AppKit

/// State machine deciding when reopening the history panel should snap back to the newest (leftmost) card.
struct HistoryScrollResetTracker: Sendable {
    /// Whether a copy (or explicit state reset) occurred since the panel was last actively visible.
    private(set) var hasPendingReset: Bool = false
    /// Monotonically increasing token consumed by the history scroll bridge to snap to `x = 0`.
    private(set) var generation: Int = 0

    /// Records a clipboard capture event, flagging a leading-edge reset only when the panel is not actively open.
    /// - Parameter isPanelActivelyPresented: `true` while the panel is visible on screen and not sliding closed.
    mutating func recordCapture(isPanelActivelyPresented: Bool) {
        guard !isPanelActivelyPresented else { return }
        hasPendingReset = true
    }

    /// Explicitly schedules a leading-edge reset for the next panel presentation (e.g. after pasting or resetting history).
    mutating func requestResetOnNextPresentation() {
        hasPendingReset = true
    }

    /// Consumes any pending reset right before the panel renders its first frame.
    /// - Returns: `true` when `generation` advanced and the history shelf must snap to the leading card immediately.
    mutating func consumeForPresentation() -> Bool {
        guard hasPendingReset else { return false }
        hasPendingReset = false
        generation += 1
        return true
    }

    /// Resets the enclosing horizontal `NSScrollView` back to `x = 0` synchronously without animation.
    /// - Parameter scrollView: Horizontal `NSScrollView` backing the history card shelf.
    @MainActor
    static func snapToLeadingEdge(_ scrollView: NSScrollView) {
        /// Clip view managing the scroll offset of `scrollView`.
        let clipView = scrollView.contentView
        /// Current visible origin of the clip view.
        let currentOrigin = clipView.bounds.origin
        guard currentOrigin.x != 0 else { return }
        /// Target leading origin preserving any vertical coordinate.
        let leadingOrigin = NSPoint(x: 0, y: currentOrigin.y)
        clipView.scroll(to: leadingOrigin)
        scrollView.reflectScrolledClipView(clipView)
    }
}
