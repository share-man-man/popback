import AppKit
import SwiftUI

/// Shared helper writing auxiliary strings from previewers (such as RGB/HSL or URL copies)
/// onto the general pasteboard while marking them with `OwnPasteboardWrite` so `ClipboardMonitor` ignores them.
@MainActor
enum QuickLookClipboardHelper {
    /// Writes `text` to `pasteboard` and marks the write as originating from Popback.
    /// - Parameters:
    ///   - text: Plain-text value to place on the clipboard.
    ///   - pasteboard: Destination pasteboard; defaults to `.general`.
    static func copyText(_ text: String, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        OwnPasteboardWrite.mark(pasteboard)
    }
}

/// Reusable toolbar zoom controls shared by `ImageClipPreviewer` and image file previews.
struct PreviewZoomToolbarControls: View {
    /// Observed zoom controller bound to the active `ZoomableImageView`.
    @ObservedObject var zoom: ImageZoomController

    var body: some View {
        HStack(spacing: 0) {
            zoomButton(systemImage: "minus", help: "Zoom Out (⌘-)", enabled: zoom.canZoomOut) {
                zoom.perform(.zoomOut)
            }

            Button {
                zoom.toggleFitAndActualSize()
            } label: {
                /// Compact label displaying either "Fit" or the rounded zoom percentage.
                let label = zoom.isFitted
                    ? String(localized: "Fit")
                    : "\(Int((zoom.magnification * 100).rounded()))%"
                Text(label)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .frame(width: 44, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(zoom.isFitted
                ? String(localized: "Actual Size (double-click image)")
                : String(localized: "Fit to Window (⌘0)"))

            zoomButton(systemImage: "plus", help: "Zoom In (⌘+)", enabled: zoom.canZoomIn) {
                zoom.perform(.zoomIn)
            }
        }
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    /// Builds one compact `-` or `+` zoom icon button.
    /// - Parameters:
    ///   - systemImage: SF Symbol name for the button icon.
    ///   - help: Localized tooltip text.
    ///   - enabled: Whether zooming further in this direction is permitted.
    ///   - action: Action invoked on press.
    private func zoomButton(
        systemImage: String,
        help: LocalizedStringKey,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .opacity(enabled ? 1 : 0.35)
        .disabled(!enabled)
        .help(help)
    }
}

/// Compact pill-style mode switcher used inside preview toolbars (e.g., Formatted/Plain, Rendered/Source).
struct PreviewModeSegmentedControl<Option: Hashable>: View {
    /// Descriptor pairing one selectable option value with its localized title.
    struct Item: Identifiable {
        /// Option value represented by this segment.
        let value: Option
        /// Localized short label displayed inside the segment.
        let title: LocalizedStringKey
        /// Stable identifier derived from `value`.
        var id: Option { value }
    }

    /// Ordered segments shown side by side.
    let items: [Item]
    /// Currently active option.
    @Binding var selection: Option

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { entry in
                /// Whether this segment represents the active mode.
                let isSelected = selection == entry.value
                Button {
                    selection = entry.value
                } label: {
                    Text(entry.title)
                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(
                            isSelected ? Color.white.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// Compact icon button styled consistently for Quick Look toolbar actions.
struct PreviewToolbarIconButton: View {
    /// SF Symbol name for the icon.
    let systemImage: String
    /// Localized tooltip shown on hover.
    let help: LocalizedStringKey
    /// Whether the button is interactive.
    var isEnabled: Bool = true
    /// Callback executed on click.
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 26)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .disabled(!isEnabled)
        .help(help)
    }
}

/// Centered placeholder message displayed when an image, file, or payload cannot be rendered.
struct PreviewPlaceholderView: View {
    /// SF Symbol name illustrating the empty or error state.
    let systemImage: String
    /// Primary localized message.
    let title: LocalizedStringKey
    /// Optional secondary caption (such as a missing file path).
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(.tertiary)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            if let detail, !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Scrollable, read-only AppKit `NSTextView` rendering formatted `NSAttributedString` documents
/// (RTF and locally sanitized HTML) on a paper-toned canvas that preserves author colors faithfully.
struct AttributedDocumentTextView: NSViewRepresentable {
    /// Formatted attributed document to display.
    let attributedString: NSAttributedString
    /// Insets around the document text inside the scroll view.
    var contentInsets: NSEdgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)

    /// Creates the scrollable read-only `NSTextView` backing the formatted document view.
    /// - Parameter context: SwiftUI representable context.
    func makeNSView(context: Context) -> NSScrollView {
        /// Scroll view hosting the read-only attributed text view.
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        scrollView.scrollerStyle = .overlay

        /// Wrapping text container tracking the scroll view's width.
        let textContainer = NSTextContainer(
            size: NSSize(width: scrollView.contentSize.width, height: .greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        textContainer.lineFragmentPadding = 0

        /// Layout manager and storage paired with `textContainer`.
        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)
        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)

        /// Read-only rich text view supporting selection and copying.
        let textView = NSTextView(frame: .zero, textContainer: textContainer)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = .zero
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = contentInsets

        textView.textStorage?.setAttributedString(attributedString)
        return scrollView
    }

    /// Updates the displayed attributed document when the clip or decoded string changes.
    /// - Parameters:
    ///   - scrollView: Existing scroll view managed by SwiftUI.
    ///   - context: SwiftUI representable context.
    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = contentInsets
        if textView.attributedString() != attributedString {
            textView.textStorage?.setAttributedString(attributedString)
            textView.scrollToBeginningOfDocument(nil)
        }
    }
}
