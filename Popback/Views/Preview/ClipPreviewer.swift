import CoreGraphics
import SwiftUI

/// Execution context passed into every `ClipPreviewer` when constructing toolbar controls and body views.
@MainActor
struct ClipPreviewContext {
    /// Active clipboard record being rendered.
    let item: ClipboardItem
    /// Live Quick Look session holding shared zoom, mode toggles, and file-group selection.
    let session: QuickLookSession
    /// Application state providing editing hooks, card color preferences, and toast feedback.
    let appState: AppState
    /// Dismisses the active Quick Look session.
    let onClose: () -> Void
    /// Pastes the active clipboard record.
    let onPaste: () -> Void
}

/// Strategy protocol implemented by every specialized card-type previewer and `DefaultClipPreviewer`.
@MainActor
protocol ClipPreviewer {
    /// Stable canonical identifier for this previewer.
    var id: ClipPreviewerID { get }

    /// Returns `true` when this previewer knows how to render `item`.
    /// - Parameter item: Clipboard record being evaluated.
    func matches(_ item: ClipboardItem) -> Bool

    /// Returns the preferred bubble body size for `item` within `maxSize`.
    /// - Parameters:
    ///   - item: Clipboard record being previewed.
    ///   - session: Active session carrying cached image dimensions or active file state.
    ///   - maxSize: Maximum screen-clamped dimensions available above the anchored card.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize

    /// Localized type label displayed in the Quick Look toolbar and footer.
    /// - Parameter item: Clipboard record being previewed.
    func typeTitle(for item: ClipboardItem) -> String

    /// SF Symbol name representing the card type in the toolbar badge.
    /// - Parameter item: Clipboard record being previewed.
    func typeSystemImage(for item: ClipboardItem) -> String

    /// Primary metadata string shown on the leading side of the footer.
    /// - Parameters:
    ///   - item: Clipboard record being previewed.
    ///   - session: Active session holding dynamic previewer facts such as selected file info.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String

    /// Optional type-specific controls inserted into the Quick Look toolbar before the standard actions.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView?

    /// Builds the primary preview body view for `item`.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView
}

extension ClipPreviewer {
    /// Default type title matching `ContentType.displayName`.
    /// - Parameter item: Clipboard record being previewed.
    func typeTitle(for item: ClipboardItem) -> String {
        item.contentType.displayName
    }

    /// Default SF Symbol matching `ContentType.systemImage`.
    /// - Parameter item: Clipboard record being previewed.
    func typeSystemImage(for item: ClipboardItem) -> String {
        item.contentType.systemImage
    }

    /// Default empty toolbar accessory when a previewer needs no extra toolbar controls.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView? {
        nil
    }
}

/// Registry resolving the specialized `ClipPreviewer` for each card type, with a guaranteed
/// `defaultPreviewer` fallback whenever no specialized previewer claims an item.
@MainActor
struct ClipPreviewerRegistry {
    /// Shared production registry wired with every built-in specialized previewer and the default fallback.
    static let shared = ClipPreviewerRegistry()

    /// Ordered specialized previewers queried before falling back to `defaultPreviewer`.
    let previewers: [any ClipPreviewer]
    /// Fallback previewer guaranteed to handle any unmatched or unknown clipboard item.
    let defaultPreviewer: any ClipPreviewer

    /// Creates a previewer registry with custom or default previewer lists.
    /// - Parameters:
    ///   - previewers: Ordered specialized previewers evaluated first.
    ///   - defaultPreviewer: Fallback previewer used when no specialized previewer matches.
    init(
        previewers: [any ClipPreviewer] = [
            ImageClipPreviewer(),
            ColorClipPreviewer(),
            LinkClipPreviewer(),
            FileGroupClipPreviewer(),
            SingleFileClipPreviewer(),
            RichTextClipPreviewer(),
            HTMLClipPreviewer(),
            PlainTextClipPreviewer(),
        ],
        defaultPreviewer: any ClipPreviewer = DefaultClipPreviewer()
    ) {
        self.previewers = previewers
        self.defaultPreviewer = defaultPreviewer
    }

    /// Resolves the best-matching previewer for `item`, falling back to `defaultPreviewer`.
    /// - Parameter item: Clipboard record to preview.
    /// - Returns: The first matching specialized previewer, or `defaultPreviewer`.
    func previewer(for item: ClipboardItem) -> any ClipPreviewer {
        previewers.first { $0.matches(item) } ?? defaultPreviewer
    }
}
