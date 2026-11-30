import AppKit
import CoreGraphics
import SwiftUI

/// Dedicated previewer for Rich Text (RTF) clips, rendering styled attributed text on a clean
/// paper canvas with a toolbar toggle to inspect the plain-text representation.
@MainActor
struct RichTextClipPreviewer: ClipPreviewer {
    /// Canonical previewer identifier.
    let id: ClipPreviewerID = .richText

    /// Matches rich-text clipboard items.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        item.contentType == .richText
    }

    /// Sizes the popover based on the rich-text clip's text length with room for formatted styling.
    /// - Parameters:
    ///   - item: Rich-text clipboard item.
    ///   - session: Active Quick Look session.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        /// Plain-text string used to estimate natural height and width.
        let text = item.textContent ?? ""
        /// Base text-derived dimensions expanded slightly to frame the document sheet cleanly.
        let base = ClipPreviewRouting.preferredTextBubbleSize(for: text, maxSize: maxSize)
        return CGSize(
            width: min(max(base.width, 520), maxSize.width),
            height: min(max(base.height + 36, 320), maxSize.height)
        )
    }

    /// Returns character count and RTF format label for the footer.
    /// - Parameters:
    ///   - item: Rich-text clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        /// Character count of the plain-text summary.
        let charCount = item.textContent?.count ?? 0
        return String(localized: "\(charCount) chars") + " · RTF"
    }

    /// Adds a Formatted / Plain Text segmented switch to the toolbar.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView? {
        AnyView(RichTextModeToolbarAccessory(session: context.session))
    }

    /// Builds the rich-text preview body view.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        AnyView(
            RichTextPreviewBody(
                item: context.item,
                mode: context.session.richTextMode
            )
        )
    }
}

/// Toolbar mode switch allowing users to toggle between Formatted RTF and Plain Text views.
private struct RichTextModeToolbarAccessory: View {
    /// Observed Quick Look session storing `richTextMode`.
    @Bindable var session: QuickLookSession

    var body: some View {
        PreviewModeSegmentedControl(
            items: [
                .init(value: .formatted, title: "Formatted"),
                .init(value: .plainText, title: "Plain Text"),
            ],
            selection: $session.richTextMode
        )
    }
}

/// Body view decoding RTF data into `NSAttributedString` or showing the plain-text fallback.
private struct RichTextPreviewBody: View {
    /// Rich-text clipboard item.
    let item: ClipboardItem
    /// Active display mode selected in the toolbar.
    let mode: RichTextPreviewMode
    /// Decoded `NSAttributedString` cached per clip ID.
    @State private var attributedDocument: NSAttributedString?

    var body: some View {
        Group {
            if mode == .formatted, let attributedDocument {
                // Render formatted RTF on a warm ivory paper sheet so original black/colored typography stays legible.
                AttributedDocumentTextView(attributedString: attributedDocument)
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
                    text: item.textContent ?? "...",
                    isMonospaced: false,
                    fontSize: 14,
                    lineSpacing: 5
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item.id) {
            attributedDocument = NSAttributedString(rtf: item.rawData, documentAttributes: nil)
        }
    }
}
