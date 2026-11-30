import SwiftUI

/// Inline preview wrapper delegating to `ClipPreviewerRegistry` so any inline preview
/// shares the exact same specialized previewers and fallback previewer as Quick Look.
struct PreviewView: View {
    /// Clipboard item to preview inline.
    let item: ClipboardItem
    /// Dismisses the inline preview.
    let onClose: () -> Void
    /// Pastes the previewed clipboard item.
    let onPaste: () -> Void

    @Environment(AppState.self) private var appState
    /// Local session keeping zoom, mode switches, and File Group file selection active while inline.
    @State private var session: QuickLookSession

    /// Initializes the inline preview view with a dedicated `QuickLookSession` for `item`.
    /// - Parameters:
    ///   - item: Clipboard item to preview.
    ///   - onClose: Dismissal callback.
    ///   - onPaste: Paste callback.
    init(
        item: ClipboardItem,
        onClose: @escaping () -> Void,
        onPaste: @escaping () -> Void
    ) {
        self.item = item
        self.onClose = onClose
        self.onPaste = onPaste
        _session = State(initialValue: QuickLookSession(item: item))
    }

    var body: some View {
        ClipboardQuickLookView(
            session: session,
            showsBackdrop: false,
            onClose: onClose,
            onPaste: { _ in onPaste() }
        )
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.QuickLook.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.QuickLook.cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.15), radius: 20, y: 6)
        .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .onChange(of: item.id) { _, _ in
            session.update(item: item, screenFrame: .zero, visiblePanelFrame: .zero)
        }
    }
}
