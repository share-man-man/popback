import CoreGraphics
import Foundation
import SwiftUI

/// Generic fallback previewer used whenever no specialized `ClipPreviewer` claims a clipboard item
/// (such as `.unknown` items or clips with malformed payloads).
@MainActor
struct DefaultClipPreviewer: ClipPreviewer {
    /// Canonical fallback previewer identifier.
    let id: ClipPreviewerID = .defaultFallback

    /// Matches every clipboard item as the registry's guaranteed fallback.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        true
    }

    /// Returns a balanced default bubble size (or text-fitted size when plain text is present).
    /// - Parameters:
    ///   - item: Unspecialized clipboard item.
    ///   - session: Active Quick Look session.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        if let text = item.textContent, !text.isEmpty {
            return ClipPreviewRouting.preferredTextBubbleSize(for: text, maxSize: maxSize)
        }
        /// Default fallback size clamped to available screen dimensions.
        let target = DesignTokens.QuickLook.fallbackPreferredSize
        return CGSize(
            width: min(target.width, maxSize.width),
            height: min(target.height, maxSize.height)
        )
    }

    /// Displays byte size (or character count when text is available) in the footer.
    /// - Parameters:
    ///   - item: Unspecialized clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        if let text = item.textContent, !text.isEmpty {
            return String(localized: "\(text.count) chars")
        }
        return ByteCountFormatter.string(fromByteCount: Int64(item.rawData.count), countStyle: .file)
    }

    /// Builds the fallback preview body showing text if available, UTF-8 text if decodable, or a metadata summary.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        AnyView(DefaultClipPreviewBody(item: context.item))
    }
}

/// Generic body view rendering fallback text or binary payload metadata.
private struct DefaultClipPreviewBody: View {
    /// Clipboard item handled by the fallback previewer.
    let item: ClipboardItem

    var body: some View {
        /// Displayable string resolved from `textContent` or raw UTF-8 payload.
        let displayText: String? = {
            if let text = item.textContent, !text.isEmpty {
                return text
            }
            if !item.rawData.isEmpty,
               let decoded = String(data: item.rawData.prefix(DesignTokens.QuickLook.fileTextPreviewByteLimit), encoding: .utf8),
               !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return decoded
            }
            return nil
        }()

        if let displayText {
            SelectableTextView(
                text: displayText,
                isMonospaced: TextCodeDetector.isCodeLike(displayText),
                fontSize: 13.5,
                lineSpacing: 5
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            /// Formatted byte count of the opaque clipboard payload.
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(item.rawData.count), countStyle: .file)
            PreviewPlaceholderView(
                systemImage: item.contentType.systemImage,
                title: "No rich preview available",
                detail: "\(item.contentType.displayName) · \(sizeText)"
            )
        }
    }
}
