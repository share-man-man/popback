// Caches lightweight image and file card footer metadata so scrolling never faults external blobs.
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Facts about a clip that its card footer shows without faulting external image payloads on every redraw.
@MainActor
enum ClipMetadata {
    /// Pixel dimensions, format name, and encoded byte size of an image clip.
    struct ImageInfo: Equatable, Sendable {
        /// Orientation-adjusted width in pixels.
        let pixelWidth: Int
        /// Orientation-adjusted height in pixels.
        let pixelHeight: Int
        /// Short format name such as `"PNG"` or `"JPEG"`, if known.
        let formatName: String?
        /// Size of the stored image payload in bytes.
        let byteCount: Int64
    }

    /// Cached image summary allowing corrupt/unparseable images to remember their byte count without re-reading `rawData`.
    private struct CachedImageSummary {
        /// Decoded header facts, or `nil` when ImageIO could not parse the image header.
        let info: ImageInfo?
        /// Stored byte size used for fallback formatting when `info` is `nil`.
        let byteCount: Int64
    }

    /// What a file clip points to on disk.
    enum FileInfo {
        case file(byteCount: Int64)
        case folder
        /// A multi-file copy reports the item count without opening files on disk.
        case group(count: Int)
        /// The file was moved or deleted since it was copied.
        case missing
    }

    /// Image summaries keyed by clip ID so redraws and hover animations never touch `item.rawData`.
    private static var imageSummaryCache: [UUID: CachedImageSummary] = [:]
    /// File facts keyed by clip ID.
    private static var fileInfoCache: [UUID: FileInfo] = [:]

    /// Extracts image header metadata directly from in-memory `rawData` at capture time and populates both
    /// the persisted model columns and the in-memory cache.
    /// - Parameters:
    ///   - item: Image `ClipboardItem` being created or updated.
    ///   - rawData: In-memory image bytes already held by the caller.
    static func populateImageMetadata(on item: ClipboardItem, from rawData: Data) {
        /// Byte length of the in-memory payload.
        let byteCount = Int64(rawData.count)
        /// Header metadata parsed via ImageIO without full pixel decompression.
        let info = readImageInfo(from: rawData, byteCount: byteCount)
        item.rawByteCount = byteCount
        item.imagePixelWidth = info?.pixelWidth
        item.imagePixelHeight = info?.pixelHeight
        item.imageFormatName = info?.formatName
        imageSummaryCache[item.id] = CachedImageSummary(info: info, byteCount: byteCount)
    }

    /// Returns image dimensions and format without faulting `item.rawData` when persisted or cached metadata exists.
    /// - Parameter item: An image clip.
    /// - Returns: `ImageInfo` when available, or `nil` if the payload is not a readable image.
    static func imageInfo(for item: ClipboardItem) -> ImageInfo? {
        resolvedImageSummary(for: item).info
    }

    /// Builds the localized footer string (`"PNG · 1920 × 1080 · 828 KB"`) without faulting `item.rawData`
    /// once metadata has been captured or cached.
    /// - Parameter item: An image clip.
    /// - Returns: Formatted footer summary string.
    static func imageFooterSummary(for item: ClipboardItem) -> String {
        /// Cached or persisted image summary.
        let summary = resolvedImageSummary(for: item)
        /// Human-readable file size string.
        let sizeText = ByteCountFormatter.string(fromByteCount: summary.byteCount, countStyle: .file)
        guard let info = summary.info else { return sizeText }
        /// Pixel dimensions text.
        let dimensions = "\(info.pixelWidth) × \(info.pixelHeight)"
        return [info.formatName, dimensions, sizeText].compactMap { $0 }.joined(separator: " · ")
    }

    /// Looks up the copied file on disk.
    /// - Parameter item: A clip containing one or more file references.
    static func fileInfo(for item: ClipboardItem) -> FileInfo {
        if let cached = fileInfoCache[item.id] {
            return cached
        }
        let info = readFileInfo(from: item.rawData)
        fileInfoCache[item.id] = info
        return info
    }

    /// Clears cached image and file facts so they are re-read on demand.
    static func clear() {
        imageSummaryCache.removeAll()
        fileInfoCache.removeAll()
    }

    /// Resolves image metadata from persisted columns first, then in-memory cache, faulting `rawData` at most once
    /// for legacy pre-migration records.
    /// - Parameter item: An image clip.
    /// - Returns: Resolved `CachedImageSummary`.
    private static func resolvedImageSummary(for item: ClipboardItem) -> CachedImageSummary {
        if let cached = imageSummaryCache[item.id] {
            return cached
        }

        if let byteCount = item.rawByteCount,
           let width = item.imagePixelWidth,
           let height = item.imagePixelHeight {
            /// Reconstructed metadata directly from lightweight SQLite columns (zero external blob I/O).
            let info = ImageInfo(
                pixelWidth: width,
                pixelHeight: height,
                formatName: item.imageFormatName,
                byteCount: byteCount
            )
            let summary = CachedImageSummary(info: info, byteCount: byteCount)
            imageSummaryCache[item.id] = summary
            return summary
        }

        // Fallback for legacy image records created before image dimension columns existed.
        /// External image bytes faulted once for legacy records.
        let data = item.rawData
        /// Total byte length of the legacy payload.
        let byteCount = Int64(data.count)
        /// Parsed ImageIO header properties.
        let info = readImageInfo(from: data, byteCount: byteCount)
        item.rawByteCount = byteCount
        item.imagePixelWidth = info?.pixelWidth
        item.imagePixelHeight = info?.pixelHeight
        item.imageFormatName = info?.formatName
        let summary = CachedImageSummary(info: info, byteCount: byteCount)
        imageSummaryCache[item.id] = summary
        return summary
    }

    /// Reads pixel size and format from an image header via ImageIO without decoding full pixel buffers.
    /// - Parameters:
    ///   - data: Encoded image data (PNG, JPEG, TIFF, HEIC...).
    ///   - byteCount: Known byte length of `data`.
    /// - Returns: Parsed `ImageInfo`, or `nil` when header properties are unavailable.
    private static func readImageInfo(from data: Data, byteCount: Int64) -> ImageInfo? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        // EXIF orientations 5–8 are rotated a quarter turn, so the image is
        // shown with width and height swapped.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let isRotated = (5...8).contains(orientation)
        // Format name from the source's type, e.g. public.png → "PNG".
        let formatName = (CGImageSourceGetType(source) as String?)
            .flatMap { UTType($0)?.preferredFilenameExtension?.uppercased() }
        return ImageInfo(
            pixelWidth: isRotated ? height : width,
            pixelHeight: isRotated ? width : height,
            formatName: formatName,
            byteCount: byteCount
        )
    }

    /// - Parameter data: The stored Finder selection.
    private static func readFileInfo(from data: Data) -> FileInfo {
        guard let files = FileClip(data: data), let url = files.urls.first else { return .missing }
        if files.urls.count > 1 { return .group(count: files.urls.count) }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return .missing
        }
        if attributes[.type] as? FileAttributeType == .typeDirectory {
            return .folder
        }
        return .file(byteCount: (attributes[.size] as? NSNumber)?.int64Value ?? 0)
    }
}
