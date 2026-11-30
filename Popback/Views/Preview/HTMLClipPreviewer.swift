import AppKit
import CoreGraphics
import SwiftUI

/// Dedicated previewer for HTML clips supporting locally sanitized rendered preview and raw HTML source.
@MainActor
struct HTMLClipPreviewer: ClipPreviewer {
    /// Canonical previewer identifier.
    let id: ClipPreviewerID = .html

    /// Matches HTML clipboard items.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        item.contentType == .html
    }

    /// Sizes the popover comfortably for rendered HTML cards or markup inspection.
    /// - Parameters:
    ///   - item: HTML clipboard item.
    ///   - session: Active Quick Look session.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        /// Plain text or raw markup used to gauge content volume.
        let sample = item.textContent ?? String(data: item.rawData, encoding: .utf8) ?? ""
        /// Text-derived dimensions expanded slightly for rendered margins.
        let base = ClipPreviewRouting.preferredTextBubbleSize(for: sample, maxSize: maxSize)
        return CGSize(
            width: min(max(base.width, 560), maxSize.width),
            height: min(max(base.height + 40, 340), maxSize.height)
        )
    }

    /// Returns formatted payload size and HTML format label for the footer.
    /// - Parameters:
    ///   - item: HTML clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        /// Human-readable HTML byte count.
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(item.rawData.count), countStyle: .file)
        return "\(sizeText) · HTML"
    }

    /// Adds a Rendered / Source segmented switch to the toolbar.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView? {
        AnyView(HTMLModeToolbarAccessory(session: context.session))
    }

    /// Builds the HTML rendered/source preview body view.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        AnyView(
            HTMLPreviewBody(
                item: context.item,
                mode: context.session.htmlMode
            )
        )
    }
}

/// Toolbar switch toggling between Rendered HTML and raw HTML Source views.
private struct HTMLModeToolbarAccessory: View {
    /// Observed Quick Look session holding `htmlMode`.
    @Bindable var session: QuickLookSession

    var body: some View {
        PreviewModeSegmentedControl(
            items: [
                .init(value: .rendered, title: "Rendered"),
                .init(value: .source, title: "Source"),
            ],
            selection: $session.htmlMode
        )
    }
}

/// Body view rendering locally sanitized HTML on a paper canvas or displaying monospaced HTML markup.
private struct HTMLPreviewBody: View {
    /// HTML clipboard item.
    let item: ClipboardItem
    /// Active display mode selected in the toolbar.
    let mode: HTMLPreviewMode
    /// Rendered attributed string decoded from sanitized HTML bytes.
    @State private var renderedDocument: NSAttributedString?
    /// Raw UTF-8 HTML source string.
    @State private var rawSource: String = ""

    var body: some View {
        Group {
            if mode == .source {
                SelectableTextView(
                    text: rawSource.isEmpty ? (item.textContent ?? "") : rawSource,
                    isMonospaced: true,
                    fontSize: 13,
                    lineSpacing: 4.5
                )
            } else if let renderedDocument {
                AttributedDocumentTextView(attributedString: renderedDocument)
                    .background(DesignTokens.QuickLook.documentPaperBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.75)
                    )
                    .padding(14)
                    .environment(\.colorScheme, .light)
            } else {
                SelectableTextView(
                    text: item.textContent ?? rawSource,
                    isMonospaced: false,
                    fontSize: 14,
                    lineSpacing: 5
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item.id) {
            /// UTF-8 decoded raw HTML markup.
            let html = String(data: item.rawData, encoding: .utf8) ?? ""
            rawSource = html
            renderedDocument = nil
            guard !html.isEmpty else { return }

            // Strip scripts and external URLs so clipboard HTML renders offline with zero network calls.
            /// Locally sanitized HTML wrapped with readable system typography defaults.
            let sanitized = ClipPreviewRouting.sanitizeHTMLForOfflinePreview(html)
            let wrapped = """
            <html><head><meta charset="utf-8"><style>
            body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 14px; line-height: 1.5; color: #1C1917; margin: 0; }
            code, pre { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12.5px; }
            </style></head><body>\(sanitized)</body></html>
            """
            guard let data = wrapped.data(using: .utf8) else { return }
            /// Options ensuring UTF-8 decoding during offline HTML-to-attributed conversion.
            let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
                .characterEncoding: String.Encoding.utf8.rawValue,
            ]
            renderedDocument = NSAttributedString(html: data, options: options, documentAttributes: nil)
        }
    }
}
