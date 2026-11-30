import AppKit

@MainActor
final class ClipboardQuickLookPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            // Omit `.nonactivatingPanel` so Quick Look can become truly active in WindowServer
            // (`NSRunningApplication.current.isActive == true`) and receive synthesized trackpad `.magnify` gestures.
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = false
        // Non-activating panels belong to an inactive menu-bar app, so enable tooltips explicitly.
        allowsToolTipsWhenApplicationIsInactive = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
