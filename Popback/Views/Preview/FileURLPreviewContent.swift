import AppKit
import AVKit
import ImageIO
import PDFKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Summary facts extracted asynchronously for a local file URL on disk.
struct LocalFileInspectorSummary: Sendable {
    /// Localized file kind description (e.g., "Application", "PNG image", "Folder").
    let kindDescription: String?
    /// Formatted file byte count when applicable.
    let formattedSize: String?
    /// Bundle short version string for `.app` bundles, if available.
    let bundleVersion: String?
    /// Formatted last modification timestamp.
    let formattedModifiedDate: String?
    /// Number of visible items inside a folder when previewing a directory.
    let folderItemCount: Int?
    /// Compact one-line metadata string surfaced in the Quick Look footer.
    var footerSummary: String? {
        /// Ordered non-empty facts joined with a middle dot.
        let parts: [String] = [
            kindDescription,
            bundleVersion.map { "v\($0)" },
            formattedSize,
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// One child row displayed when previewing a local directory.
struct FolderChildEntry: Identifiable, Sendable {
    /// Full child URL used as a stable identity.
    let url: URL
    /// Child filename.
    let name: String
    /// Whether the child itself is a regular directory.
    let isDirectory: Bool
    /// Optional formatted file size for regular files.
    let formattedSize: String?
    /// Stable identity derived from `url`.
    var id: URL { url }
}

/// Loaded preview payload resolved asynchronously off the main actor for a single local file URL.
private enum LoadedFilePreview: Sendable {
    /// Still inspecting the file on disk.
    case loading
    /// Target file does not exist on disk.
    case missing
    /// Decoded bitmap image (`CGImage` is `Sendable`, wrapped into `NSImage` on `@MainActor`).
    case image(CGImage, Int, Int)
    /// PDF document rendered natively by `PDFKit`.
    case pdf(URL, Int)
    /// Audio or video file rendered by `AVKit`.
    case media(URL)
    /// Rich text document decoded from `.rtf` / `.rtfd` bytes.
    case richText(URL)
    /// UTF-8 text or source code with optional truncation flag when exceeding byte cap.
    case text(content: String, isMonospaced: Bool, isTruncated: Bool)
    /// Directory contents list and total visible item count.
    case folder(entries: [FolderChildEntry], totalCount: Int)
    /// Application bundle or generic binary file with optional Quick Look thumbnail image.
    case inspector(thumbnail: CGImage?, isAppBundle: Bool)
}

/// Shared rich local-file preview view reused by both `SingleFileClipPreviewer` and `FileGroupClipPreviewer`.
struct FileURLPreviewContent: View {
    /// Local file URL to inspect and render.
    let url: URL
    /// Active Quick Look session receiving zoom capability and footer summary updates.
    let session: QuickLookSession
    /// Invoked after opening or revealing the file in Finder so Quick Look can dismiss cleanly.
    let onOpenOrReveal: () -> Void

    /// Loaded preview payload for `url`.
    @State private var loaded: LoadedFilePreview = .loading
    /// Inspector metadata summary for `url`.
    @State private var summary: LocalFileInspectorSummary?
    /// Main-actor `NSImage` built from a loaded `.image` `CGImage` so `ZoomableImageView` keeps identity stable.
    @State private var previewNSImage: NSImage?
    /// Main-actor `NSAttributedString` decoded for `.rtf` / `.rtfd` files.
    @State private var richTextDocument: NSAttributedString?

    var body: some View {
        Group {
            switch loaded {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .missing:
                PreviewPlaceholderView(
                    systemImage: "exclamationmark.triangle",
                    title: "File Not Found",
                    detail: url.path
                )

            case .image:
                if let previewNSImage {
                    ZoomableImageView(image: previewNSImage, controller: session.zoom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    PreviewPlaceholderView(systemImage: "photo", title: "Unable to load image")
                }

            case .pdf(let pdfURL, _):
                PDFKitPreviewView(url: pdfURL)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .media(let mediaURL):
                MediaPlayerPreviewView(url: mediaURL)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .richText:
                if let richTextDocument {
                    AttributedDocumentTextView(attributedString: richTextDocument)
                        .background(DesignTokens.QuickLook.documentPaperBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.75)
                        )
                        .padding(14)
                        .environment(\.colorScheme, .light)
                } else {
                    inspectorCard(thumbnail: nil, isAppBundle: false)
                }

            case .text(let content, let isMonospaced, let isTruncated):
                VStack(spacing: 0) {
                    SelectableTextView(
                        text: content,
                        isMonospaced: isMonospaced,
                        fontSize: isMonospaced ? 12.5 : 13.5,
                        lineSpacing: 4.5
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if isTruncated {
                        Divider().opacity(0.3)
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11))
                            Text("Preview truncated to first 256 KB")
                                .font(.system(size: 11))
                            Spacer()
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                    }
                }

            case .folder(let entries, let totalCount):
                folderPreview(entries: entries, totalCount: totalCount)

            case .inspector(let thumbnail, let isAppBundle):
                inspectorCard(thumbnail: thumbnail, isAppBundle: isAppBundle)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: url) {
            await loadPreview(for: url)
        }
    }

    /// Loads metadata and the best native preview representation for `targetURL`.
    /// - Parameter targetURL: Local file URL to inspect.
    @MainActor
    private func loadPreview(for targetURL: URL) async {
        loaded = .loading
        summary = nil
        previewNSImage = nil
        richTextDocument = nil
        session.supportsZoom = false
        session.activeFileSummary = nil

        /// Off-main-actor disk inspection and decoding task.
        let result = await Task.detached(priority: .userInitiated) {
            Self.loadSynchronously(url: targetURL)
        }.value

        guard !Task.isCancelled else { return }

        summary = result.summary

        switch result.payload {
        case .image(let cgImage, let pixelWidth, let pixelHeight):
            /// Point-sized `NSImage` preserving decoded pixel dimensions.
            let image = NSImage(cgImage: cgImage, size: NSSize(width: pixelWidth, height: pixelHeight))
            previewNSImage = image
            loaded = result.payload
            session.supportsZoom = true
            /// Pixel dimensions joined with optional file size for the footer.
            let dims = "\(pixelWidth) × \(pixelHeight)"
            session.activeFileSummary = [dims, result.summary.formattedSize].compactMap { $0 }.joined(separator: " · ")

        case .pdf(_, let pageCount):
            loaded = result.payload
            /// Page count combined with formatted file size.
            let pages = String(localized: "\(pageCount) pages")
            session.activeFileSummary = [pages, result.summary.formattedSize].compactMap { $0 }.joined(separator: " · ")

        case .richText(let rtfURL):
            /// Read formatted RTF/RTFD document on the main actor.
            let document = try? NSAttributedString(url: rtfURL, options: [:], documentAttributes: nil)
            richTextDocument = document
            loaded = document != nil ? result.payload : .inspector(thumbnail: nil, isAppBundle: false)
            session.activeFileSummary = result.summary.footerSummary

        case .inspector(_, let isAppBundle):
            // Request a Quick Look document thumbnail for non-app files (DOCX, Keynote, PSD, fonts, etc.).
            if !isAppBundle {
                /// High-resolution Quick Look thumbnail generated asynchronously by macOS.
                let qlThumb = await Self.generateQuickLookThumbnail(for: targetURL)
                guard !Task.isCancelled else { return }
                loaded = .inspector(thumbnail: qlThumb, isAppBundle: false)
            } else {
                loaded = result.payload
            }
            session.activeFileSummary = result.summary.footerSummary

        default:
            loaded = result.payload
            session.activeFileSummary = result.summary.footerSummary
        }
    }

    /// Renders a local directory's header summary and scrollable list of contained entries.
    /// - Parameters:
    ///   - entries: Up to `folderPreviewItemLimit` sorted children inside the folder.
    ///   - totalCount: Total number of visible items in the folder.
    private func folderPreview(entries: [FolderChildEntry], totalCount: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: url.lastPathComponent)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(verbatim: url.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 8)

                Text(String(localized: "\(totalCount) items"))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.07), in: Capsule())
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().opacity(0.3)

            if entries.isEmpty {
                PreviewPlaceholderView(systemImage: "folder", title: "Empty Folder")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(entries) { entry in
                            HStack(spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                                    .resizable()
                                    .frame(width: 18, height: 18)

                                Text(verbatim: entry.name)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.primary.opacity(0.92))
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                Spacer(minLength: 8)

                                if let size = entry.formattedSize {
                                    Text(verbatim: size)
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                } else if entry.isDirectory {
                                    Text("Folder")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }

                        if totalCount > entries.count {
                            Text(String(localized: "+\(totalCount - entries.count) more items"))
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 6)
                                .padding(.horizontal, 12)
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    /// Renders a macOS Quick Look-style inspector card with icon/thumbnail, metadata grid, and Finder actions.
    /// - Parameters:
    ///   - thumbnail: Optional Quick Look rendered thumbnail for document files.
    ///   - isAppBundle: Whether `url` represents an application/package bundle.
    private func inspectorCard(thumbnail: CGImage?, isAppBundle: Bool) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                if let thumbnail {
                    /// Wrapped Quick Look thumbnail image preserving crisp aspect ratio.
                    let nsThumb = NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
                    Image(nsImage: nsThumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 260, maxHeight: 200)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                } else {
                    /// Native system file or application icon scaled cleanly.
                    let icon = NSWorkspace.shared.icon(forFile: url.path)
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 92, height: 92)
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                }

                VStack(spacing: 4) {
                    Text(verbatim: url.lastPathComponent)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)

                    if let kind = summary?.kindDescription {
                        Text(verbatim: kind)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(spacing: 6) {
                    if let version = summary?.bundleVersion {
                        inspectorRow(label: "Version", value: version)
                    }
                    if let size = summary?.formattedSize, !isAppBundle {
                        inspectorRow(label: "Size", value: size)
                    }
                    if let modified = summary?.formattedModifiedDate {
                        inspectorRow(label: "Modified", value: modified)
                    }
                    inspectorRow(label: "Path", value: url.path, isMonospaced: true)
                }
                .padding(12)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .frame(maxWidth: 460)

                HStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        onOpenOrReveal()
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        NSWorkspace.shared.open(url)
                        onOpenOrReveal()
                    } label: {
                        Label("Open", systemImage: "arrow.up.forward.square")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity)
        }
    }

    /// Renders a single key-value row in the file metadata inspector.
    /// - Parameters:
    ///   - label: Localized metadata label.
    ///   - value: Metadata value text.
    ///   - isMonospaced: Whether to use a monospaced font (such as for filesystem paths).
    private func inspectorRow(label: LocalizedStringKey, value: String, isMonospaced: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .trailing)

            Text(verbatim: value)
                .font(isMonospaced ? .system(size: 11.5, design: .monospaced) : .system(size: 12))
                .foregroundStyle(.primary.opacity(0.9))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Off-Main-Actor File Inspection & Decoding

    /// Performs synchronous filesystem metadata reads and bounded content decoding off the main actor.
    /// - Parameter url: Local file URL to load.
    /// - Returns: Loaded preview payload paired with its extracted metadata summary.
    private nonisolated static func loadSynchronously(url: URL) -> (payload: LoadedFilePreview, summary: LocalFileInspectorSummary) {
        /// Classified rendering category for `url`.
        let category = FilePreviewCategory.classify(url: url)
        /// Metadata summary extracted from filesystem resource keys.
        let summary = readMetadata(for: url, category: category)

        switch category {
        case .missing:
            return (.missing, summary)

        case .image:
            if let decoded = loadImageCGImage(from: url) {
                return (.image(decoded.image, decoded.width, decoded.height), summary)
            }
            return (.inspector(thumbnail: nil, isAppBundle: false), summary)

        case .pdf:
            if let document = PDFDocument(url: url) {
                return (.pdf(url, document.pageCount), summary)
            }
            return (.inspector(thumbnail: nil, isAppBundle: false), summary)

        case .audioVideo:
            return (.media(url), summary)

        case .richText:
            return (.richText(url), summary)

        case .textCode, .textProse:
            if let loadedText = readBoundedText(from: url) {
                /// Enable monospaced layout for source code/config files or detected code prose.
                let monospaced = category == .textCode || TextCodeDetector.isCodeLike(loadedText.text)
                return (.text(content: loadedText.text, isMonospaced: monospaced, isTruncated: loadedText.isTruncated), summary)
            }
            return (.inspector(thumbnail: nil, isAppBundle: false), summary)

        case .folder:
            /// Sorted visible child entries capped to `folderPreviewItemLimit`.
            let listing = readFolderContents(at: url)
            /// Enriched summary carrying total child count.
            let folderSummary = LocalFileInspectorSummary(
                kindDescription: summary.kindDescription,
                formattedSize: String(localized: "\(listing.totalCount) items"),
                bundleVersion: nil,
                formattedModifiedDate: summary.formattedModifiedDate,
                folderItemCount: listing.totalCount
            )
            return (.folder(entries: listing.entries, totalCount: listing.totalCount), folderSummary)

        case .applicationBundle:
            return (.inspector(thumbnail: nil, isAppBundle: true), summary)

        case .genericFile:
            return (.inspector(thumbnail: nil, isAppBundle: false), summary)
        }
    }

    /// Reads localized kind, byte size, modification date, and optional `.app` version for `url`.
    /// - Parameters:
    ///   - url: Local file URL.
    ///   - category: Pre-classified `FilePreviewCategory`.
    private nonisolated static func readMetadata(
        for url: URL,
        category: FilePreviewCategory
    ) -> LocalFileInspectorSummary {
        /// Filesystem resource values requested in a single syscall batch.
        let keys: Set<URLResourceKey> = [
            .localizedTypeDescriptionKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .isDirectoryKey,
        ]
        let values = try? url.resourceValues(forKeys: keys)
        /// Formatted byte count for regular files.
        let formattedSize: String? = {
            guard values?.isDirectory != true, let byteCount = values?.fileSize else { return nil }
            return ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
        }()
        /// Formatted modification timestamp using the user's locale.
        let formattedDate: String? = values?.contentModificationDate.map { date in
            date.formatted(date: .abbreviated, time: .shortened)
        }
        /// Bundle version string read from `Info.plist` for application bundles.
        let bundleVersion: String? = {
            guard category == .applicationBundle, let bundle = Bundle(url: url) else { return nil }
            return bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        }()

        return LocalFileInspectorSummary(
            kindDescription: values?.localizedTypeDescription,
            formattedSize: formattedSize,
            bundleVersion: bundleVersion,
            formattedModifiedDate: formattedDate,
            folderItemCount: nil
        )
    }

    /// Decodes an orientation-correct `CGImage` from disk, capping extreme resolutions for smooth zooming.
    /// - Parameter url: Local image file URL.
    private nonisolated static func loadImageCGImage(from url: URL) -> (image: CGImage, width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        /// Image header properties used to inspect dimensions and EXIF orientation.
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawWidth = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let rawHeight = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
        let isRotated = (5...8).contains(orientation)
        let displayWidth = isRotated ? rawHeight : rawWidth
        let displayHeight = isRotated ? rawWidth : rawHeight
        /// Maximum pixel edge decoded in Quick Look to keep memory usage bounded on giant RAW/PNG files.
        let maxEdge = 4096
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(min(max(displayWidth, displayHeight), maxEdge), 1),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return (cgImage, displayWidth > 0 ? displayWidth : cgImage.width, displayHeight > 0 ? displayHeight : cgImage.height)
    }

    /// Reads up to `fileTextPreviewByteLimit` bytes from a text file so multi-gigabyte logs never stall UI.
    /// - Parameter url: Local text or source code file URL.
    private nonisolated static func readBoundedText(from url: URL) -> (text: String, isTruncated: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        /// Read one extra byte past the cap to detect whether the file was truncated.
        let byteCap = DesignTokens.QuickLook.fileTextPreviewByteLimit
        guard let raw = try? handle.read(upToCount: byteCap + 1) else { return nil }
        let isTruncated = raw.count > byteCap
        let slice = isTruncated ? raw.prefix(byteCap) : raw
        /// Decoded text preferring UTF-8 with ISO-Latin-1 fallback for legacy files.
        let text = String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1)
        guard let text else { return nil }
        return (text, isTruncated)
    }

    /// Reads visible child entries of a directory sorted with folders first, then alphabetically.
    /// - Parameter url: Local directory URL.
    private nonisolated static func readFolderContents(at url: URL) -> (entries: [FolderChildEntry], totalCount: Int) {
        /// Resource keys prefetched while enumerating directory contents.
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return ([], 0)
        }
        /// Total count of visible entries inside the directory.
        let totalCount = children.count
        /// Mapped child descriptors sorted cleanly for display.
        let mapped: [FolderChildEntry] = children.map { childURL in
            let values = try? childURL.resourceValues(forKeys: Set(keys))
            let isDir = (values?.isDirectory == true) && (values?.isPackage != true)
            let formattedSize: String? = {
                guard !isDir, let size = values?.fileSize else { return nil }
                return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
            }()
            return FolderChildEntry(
                url: childURL,
                name: childURL.lastPathComponent,
                isDirectory: isDir,
                formattedSize: formattedSize
            )
        }
        .sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        return (Array(mapped.prefix(DesignTokens.QuickLook.folderPreviewItemLimit)), totalCount)
    }

    /// Requests a high-resolution Quick Look document thumbnail from macOS (`QuickLookThumbnailing`).
    /// - Parameter url: Local file URL to thumbnail.
    /// - Returns: Rendered `CGImage` when macOS provides a richer thumbnail than a generic file icon.
    private nonisolated static func generateQuickLookThumbnail(for url: URL) async -> CGImage? {
        /// Thumbnail generation request targeting a crisp 2x Retina preview card.
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 480, height: 360),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }
}

/// Native `PDFKit` document viewer wrapped for SwiftUI Quick Look previews.
private struct PDFKitPreviewView: NSViewRepresentable {
    /// Local PDF file URL.
    let url: URL

    /// Creates a configured dark-surface `PDFView`.
    /// - Parameter context: SwiftUI representable context.
    func makeNSView(context: Context) -> PDFView {
        /// Continuous-scroll `PDFView` automatically fitting page width.
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = NSColor(white: 0.12, alpha: 1.0)
        pdfView.document = PDFDocument(url: url)
        return pdfView
    }

    /// Reloads the PDF document when `url` changes.
    /// - Parameters:
    ///   - pdfView: Existing `PDFView` instance.
    ///   - context: SwiftUI representable context.
    func updateNSView(_ pdfView: PDFView, context: Context) {
        if pdfView.document?.documentURL != url {
            pdfView.document = PDFDocument(url: url)
        }
    }
}

/// Native `AVKit` media player previewing local audio and video files without leaking playback on switch.
private struct MediaPlayerPreviewView: NSViewRepresentable {
    /// Local audio or video file URL.
    let url: URL

    /// Coordinator tracking the currently loaded URL so unnecessary player resets are avoided.
    final class Coordinator {
        /// Last URL assigned to the `AVPlayerView`.
        var currentURL: URL?
    }

    /// Creates the representable coordinator.
    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Creates an `AVPlayerView` paused by default so previews never startle the user with unexpected audio.
    /// - Parameter context: SwiftUI representable context.
    func makeNSView(context: Context) -> AVPlayerView {
        /// Inline macOS media player view with native scrub/volume controls.
        let playerView = AVPlayerView()
        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = false
        playerView.player = AVPlayer(url: url)
        context.coordinator.currentURL = url
        return playerView
    }

    /// Replaces the `AVPlayer` cleanly when switching to a different media file.
    /// - Parameters:
    ///   - playerView: Existing `AVPlayerView`.
    ///   - context: SwiftUI representable context.
    func updateNSView(_ playerView: AVPlayerView, context: Context) {
        guard context.coordinator.currentURL != url else { return }
        playerView.player?.pause()
        playerView.player = AVPlayer(url: url)
        context.coordinator.currentURL = url
    }

    /// Stops playback and releases the player when the preview closes or switches away.
    /// - Parameters:
    ///   - playerView: Dismantled `AVPlayerView`.
    ///   - coordinator: Representable coordinator.
    static func dismantleNSView(_ playerView: AVPlayerView, coordinator: Coordinator) {
        playerView.player?.pause()
        playerView.player = nil
        coordinator.currentURL = nil
    }
}
