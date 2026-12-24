import Foundation
import SwiftData

@Model
final class ClipboardItem {

    var id: UUID
    var contentTypeRaw: String
    @Attribute(.externalStorage) var rawData: Data
    var textContent: String?
    @Attribute(.externalStorage) var thumbnailData: Data?
    var sourceAppName: String?
    var sourceAppBundleId: String?
    var contentHash: String
    var copiedAt: Date
    var userTitle: String?
    var isPinned: Bool
    /// Cached payload size in bytes so card footers never fault `@Attribute(.externalStorage) rawData`.
    var rawByteCount: Int64?
    /// Cached image width in pixels (orientation-adjusted), avoiding external blob reads during scroll.
    var imagePixelWidth: Int?
    /// Cached image height in pixels (orientation-adjusted), avoiding external blob reads during scroll.
    var imagePixelHeight: Int?
    /// Cached short image format label such as `"PNG"` or `"JPEG"`.
    var imageFormatName: String?

    var contentType: ContentType {
        get { ContentType(rawValue: contentTypeRaw) ?? .unknown }
        set { contentTypeRaw = newValue.rawValue }
    }

    init(
        contentType: ContentType,
        rawData: Data,
        textContent: String? = nil,
        thumbnailData: Data? = nil,
        sourceAppName: String? = nil,
        sourceAppBundleId: String? = nil,
        contentHash: String
    ) {
        self.id = UUID()
        self.contentTypeRaw = contentType.rawValue
        self.rawData = rawData
        self.textContent = textContent
        self.thumbnailData = thumbnailData
        self.sourceAppName = sourceAppName
        self.sourceAppBundleId = sourceAppBundleId
        self.contentHash = contentHash
        self.copiedAt = Date()
        self.isPinned = false
        self.rawByteCount = Int64(rawData.count)
    }
}
