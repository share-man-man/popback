import AppKit
import CoreGraphics
import SwiftUI

/// Dedicated previewer for single-file `.fileURL` clipboard items, rendering native previews
/// for images, PDFs, audio/video, text/code, RTF, folders, and application/document metadata.
@MainActor
struct SingleFileClipPreviewer: ClipPreviewer {
    /// Canonical previewer identifier.
    let id: ClipPreviewerID = .singleFile

    /// Matches `.fileURL` clips referencing exactly one valid file URL.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        guard item.contentType == .fileURL, let files = FileClip(data: item.rawData) else {
            return false
        }
        return files.urls.count == 1
    }

    /// Chooses rich vs compact dimensions depending on the file's preview category.
    /// - Parameters:
    ///   - item: Single-file clipboard item.
    ///   - session: Active Quick Look session.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        /// Target size tailored to whether the file renders rich content or an inspector card.
        let target: CGSize
        if let url = FileClip(data: item.rawData)?.urls.first {
            switch FilePreviewCategory.classify(url: url) {
            case .image, .pdf, .audioVideo, .richText, .textCode, .textProse, .folder:
                target = DesignTokens.QuickLook.singleFileRichSize
            case .missing, .applicationBundle, .genericFile:
                target = DesignTokens.QuickLook.singleFileInfoSize
            }
        } else {
            target = DesignTokens.QuickLook.singleFileInfoSize
        }
        return CGSize(
            width: min(target.width, maxSize.width),
            height: min(target.height, maxSize.height)
        )
    }

    /// Displays the filename and live file size/kind summary in the footer.
    /// - Parameters:
    ///   - item: Single-file clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        /// Active file filename.
        let name = FileClip(data: item.rawData)?.urls.first?.lastPathComponent ?? item.textContent ?? String(localized: "File")
        if let summary = session.activeFileSummary {
            return "\(name) · \(summary)"
        }
        switch ClipMetadata.fileInfo(for: item) {
        case .file(let byteCount):
            /// Formatted byte count fallback before async inspector finishes.
            let sizeText = ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
            return "\(name) · \(sizeText)"
        case .folder:
            return "\(name) · " + String(localized: "Folder")
        case .missing:
            return "\(name) · " + String(localized: "File Not Found")
        case .group:
            return name
        }
    }

    /// Provides zoom controls for image files alongside Reveal in Finder and Open buttons.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView? {
        guard let url = FileClip(data: context.item.rawData)?.urls.first else { return nil }
        return AnyView(
            SingleFileToolbarAccessory(
                url: url,
                session: context.session,
                onDismiss: context.onClose
            )
        )
    }

    /// Builds the single-file rich content preview body.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        guard let url = FileClip(data: context.item.rawData)?.urls.first else {
            return AnyView(PreviewPlaceholderView(systemImage: "doc", title: "File Not Found"))
        }
        return AnyView(
            FileURLPreviewContent(
                url: url,
                session: context.session,
                onOpenOrReveal: context.onClose
            )
        )
    }
}

/// Toolbar controls for single-file previews: conditional image zoom + Reveal in Finder + Open.
private struct SingleFileToolbarAccessory: View {
    /// Target local file URL.
    let url: URL
    /// Observed Quick Look session controlling zoom visibility.
    let session: QuickLookSession
    /// Dismisses Quick Look after launching Finder or the file's app.
    let onDismiss: () -> Void

    var body: some View {
        /// Whether the target file currently exists on disk.
        let exists = FileManager.default.fileExists(atPath: url.path)

        HStack(spacing: 6) {
            if session.supportsZoom {
                PreviewZoomToolbarControls(zoom: session.zoom)
            }

            if exists {
                PreviewToolbarIconButton(systemImage: "folder", help: "Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    onDismiss()
                }

                PreviewToolbarIconButton(systemImage: "arrow.up.forward.square", help: "Open") {
                    NSWorkspace.shared.open(url)
                    onDismiss()
                }
            }
        }
    }
}
