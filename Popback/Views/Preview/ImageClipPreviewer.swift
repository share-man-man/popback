import AppKit
import CoreGraphics
import SwiftUI

/// Dedicated previewer for bitmap image clips with zoom, pan, and aspect-fitted popover sizing.
@MainActor
struct ImageClipPreviewer: ClipPreviewer {
    /// Canonical previewer identifier.
    let id: ClipPreviewerID = .image

    /// Matches image clipboard items.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        item.contentType == .image
    }

    /// Shapes the bubble to the image's natural aspect ratio so there is no dead surrounding space.
    /// - Parameters:
    ///   - item: Image clipboard item.
    ///   - session: Active session holding the pre-decoded image.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        /// Natural point/pixel size sourced from the cached `NSImage` or header metadata.
        let imageSize: CGSize
        if let image = session.cachedClipImage, image.size.width > 0, image.size.height > 0 {
            imageSize = image.size
        } else if let info = ClipMetadata.imageInfo(for: item) {
            imageSize = CGSize(width: info.pixelWidth, height: info.pixelHeight)
        } else {
            imageSize = .zero
        }
        return ClipPreviewRouting.preferredImageBubbleSize(
            imageSize: imageSize,
            maxSize: maxSize,
            fitMargin: ZoomingImageScrollView.fitMargin
        )
    }

    /// Returns format, pixel dimensions, and byte size for the footer.
    /// - Parameters:
    ///   - item: Image clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        /// Human-readable file size of the raw image bytes.
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(item.rawData.count), countStyle: .file)
        if let info = ClipMetadata.imageInfo(for: item) {
            /// Pixel dimensions string.
            let dimensions = "\(info.pixelWidth) × \(info.pixelHeight)"
            return [info.formatName, dimensions, sizeText].compactMap { $0 }.joined(separator: " · ")
        }
        return sizeText
    }

    /// Provides zoom controls (`-`, `Fit / %`, `+`) in the Quick Look toolbar.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView? {
        guard context.session.cachedClipImage != nil else { return nil }
        return AnyView(PreviewZoomToolbarControls(zoom: context.session.zoom))
    }

    /// Builds the zoomable image surface.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        AnyView(
            ImageClipPreviewBody(
                image: context.session.cachedClipImage,
                zoom: context.session.zoom
            )
        )
    }
}

/// Body view hosting `ZoomableImageView` or an unreadable-image placeholder.
private struct ImageClipPreviewBody: View {
    /// Decoded bitmap image, if valid.
    let image: NSImage?
    /// Shared zoom controller bound to toolbar controls and keyboard shortcuts.
    let zoom: ImageZoomController

    var body: some View {
        Group {
            if let image {
                ZoomableImageView(image: image, controller: zoom)
            } else {
                PreviewPlaceholderView(systemImage: "photo", title: "Unable to load image")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}
