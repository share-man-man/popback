// Normalized semantic fingerprinting for clipboard items across volatile rich-text and HTML serializations.
import AppKit
import CryptoKit
import Foundation

/// Computes deterministic SHA-256 content digests so semantically identical copies produce stable hashes.
@MainActor
enum ClipFingerprint {

    /// Null-byte delimiter separating framing fields inside the hashed payload.
    private static let fieldSeparator = Data([0])

    /// Canonical sRGB hex representation of default opaque black body text in light appearance.
    private static let defaultForegroundHex = "#000000FF"

    /// Default half-point font size (12pt) used when an attributed run omits an explicit `.font` key.
    private static let defaultHalfPointSize = 24

    /// Matches HTML comments such as `<!--StartFragment-->` and editor timestamp markers.
    private static let htmlCommentPattern = /<!--[\s\S]*?-->/

    /// Matches volatile runtime HTML attributes (`id`, `nonce`, `data-*`) injected on each copy.
    private static let volatileHTMLAttributePattern = /\s+(?:[Ii][Dd]|[Nn][Oo][Nn][Cc][Ee]|[Dd][Aa][Tt][Aa]-[A-Za-z0-9_:-]+)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+)/

    /// Coalesced semantic style run within a decoded rich-text document.
    private struct RichTextStyleRun: Equatable {
        /// UTF-16 character length covered by this run.
        var length: Int
        /// Normalized visual style summary for this run.
        let signature: String
    }

    /// Computes a lowercase SHA-256 hex digest representing the semantic content of a classified clip.
    /// - Parameters:
    ///   - contentType: Classified type of the clipboard item.
    ///   - rawData: Raw payload bytes captured from the pasteboard.
    ///   - textContent: Plain-text companion string, when available.
    /// - Returns: 64-character lowercase hexadecimal SHA-256 digest.
    static func compute(
        contentType: ContentType,
        rawData: Data,
        textContent: String? = nil
    ) -> String {
        /// Type-specific normalized payload bytes fed into SHA-256.
        let normalizedPayload: Data
        switch contentType {
        case .richText:
            normalizedPayload = normalizedRichTextPayload(rawData: rawData)
        case .html:
            normalizedPayload = normalizedHTMLPayload(rawData: rawData, textContent: textContent)
        case .plainText, .image, .url, .fileURL, .color, .unknown:
            normalizedPayload = rawData
        }

        /// Streaming SHA-256 hasher prefixed with `contentType` to prevent cross-type collisions.
        var hasher = SHA256()
        hasher.update(data: Data(contentType.rawValue.utf8))
        hasher.update(data: fieldSeparator)
        hasher.update(data: normalizedPayload)
        return sha256Hex(from: hasher.finalize())
    }

    // MARK: - Rich Text (RTF) Normalization

    /// Decodes RTF into an attributed string and builds a stable digest payload immune to font-table,
    /// color-catalog, and IME temporary-attribute churn while preserving visible formatting changes.
    /// - Parameter rawData: Raw RTF data from the pasteboard.
    /// - Returns: Canonical UTF-8 payload, or `rawData` if RTF decoding fails.
    private static func normalizedRichTextPayload(rawData: Data) -> Data {
        guard let attributed = NSAttributedString(rtf: rawData, documentAttributes: nil) else {
            return rawData
        }

        /// Canonical plain text with unified LF line endings.
        let normalizedText = normalizeLineEndings(in: attributed.string)
        /// Coalesced adjacent runs so transient IME segmentation keys do not alter run boundaries.
        var coalescedRuns: [RichTextStyleRun] = []
        /// Full UTF-16 range of the decoded attributed string.
        let fullRange = NSRange(location: 0, length: attributed.length)

        attributed.enumerateAttributes(in: fullRange, options: []) { attributes, range, _ in
            guard range.length > 0 else { return }
            /// Visual style token stripped of non-rendering or pointer-dependent metadata.
            let signature = richTextStyleSignature(for: attributes)
            if let lastIndex = coalescedRuns.indices.last,
               coalescedRuns[lastIndex].signature == signature {
                coalescedRuns[lastIndex].length += range.length
            } else {
                coalescedRuns.append(RichTextStyleRun(length: range.length, signature: signature))
            }
        }

        /// Serialized run table appended after the normalized text.
        let serializedRuns = coalescedRuns
            .map { "\($0.length):{\($0.signature)}" }
            .joined(separator: ";")

        /// Combined text and style representation.
        var payload = Data(normalizedText.utf8)
        payload.append(fieldSeparator)
        payload.append(Data(serializedRuns.utf8))
        return payload
    }

    /// Extracts visible styling attributes from an RTF run while ignoring CJK fallback font-name churn
    /// and dynamic catalog color wrappers.
    /// - Parameter attributes: Attributed string dictionary for a character range.
    /// - Returns: Deterministic key-value summary of visible typography and attachments.
    private static func richTextStyleSignature(for attributes: [NSAttributedString.Key: Any]) -> String {
        /// Collected non-default style descriptors in fixed order.
        var parts: [String] = []

        if let font = attributes[.font] as? NSFont {
            /// Font size quantized to 0.5pt increments to avoid floating-point drift.
            let halfPoints = Int((font.pointSize * 2).rounded())
            /// Semantic font traits preserved across CJK/system fallback font-family substitutions.
            let semanticTraits: NSFontDescriptor.SymbolicTraits = [.bold, .italic, .monoSpace]
            /// Filtered trait bitmask for bold, italic, and monospaced styling.
            let traitsMask = font.fontDescriptor.symbolicTraits.intersection(semanticTraits).rawValue
            parts.append("sz=\(halfPoints)")
            if traitsMask != 0 {
                parts.append("tr=\(traitsMask)")
            }
        } else {
            parts.append("sz=\(defaultHalfPointSize)")
        }

        if let foreground = attributes[.foregroundColor] as? NSColor,
           let hex = canonicalSRGBHex(for: foreground),
           hex != defaultForegroundHex {
            parts.append("fg=\(hex)")
        }

        if let background = attributes[.backgroundColor] as? NSColor,
           let hex = canonicalSRGBHex(for: background, ignoreTransparent: true) {
            parts.append("bg=\(hex)")
        }

        if let linkValue = attributes[.link] {
            /// Canonical string form of a URL or string link target.
            let linkText = (linkValue as? URL)?.absoluteString ?? (linkValue as? String) ?? ""
            if !linkText.isEmpty {
                parts.append("lnk=\(linkText)")
            }
        }

        if let underline = attributes[.underlineStyle] as? Int, underline != 0 {
            parts.append("ul=\(underline)")
        }

        if let strikethrough = attributes[.strikethroughStyle] as? Int, strikethrough != 0 {
            parts.append("st=\(strikethrough)")
        }

        if let attachment = attributes[.attachment] as? NSTextAttachment {
            /// Embedded attachment bytes when available, distinguishing inline files or images.
            if let attachmentBytes = attachment.contents ?? attachment.fileWrapper?.regularFileContents {
                /// Digest of the embedded attachment payload.
                let attachmentDigest = sha256Hex(from: SHA256.hash(data: attachmentBytes))
                parts.append("att=\(attachmentDigest)")
            } else {
                /// Fallback geometry marker when an attachment carries bounds without raw bytes.
                let size = attachment.bounds.size
                parts.append("attSize=\(Int(size.width.rounded()))x\(Int(size.height.rounded()))")
            }
        }

        return parts.joined(separator: ",")
    }

    /// Resolves an `NSColor` in a fixed light Aqua appearance so dynamic catalog colors (such as
    /// `NSColor.textColor`) and explicit sRGB values hash identically.
    /// - Parameters:
    ///   - color: Color attribute from an attributed string.
    ///   - ignoreTransparent: Returns `nil` when the resolved alpha channel quantizes to zero.
    /// - Returns: Uppercase `#RRGGBBAA` string, or `nil` when conversion fails or alpha is ignored.
    private static func canonicalSRGBHex(for color: NSColor, ignoreTransparent: Bool = false) -> String? {
        /// Resolved sRGB color evaluated under a deterministic light appearance.
        var resolved: NSColor?
        if let aqua = NSAppearance(named: .aqua) {
            aqua.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB)
            }
        } else {
            resolved = color.usingColorSpace(.sRGB)
        }
        guard let rgb = resolved else { return nil }
        /// Quantized 8-bit alpha channel.
        let alpha = min(max(Int((rgb.alphaComponent * 255).rounded()), 0), 255)
        if ignoreTransparent && alpha == 0 {
            return nil
        }
        /// Quantized 8-bit red channel.
        let red = min(max(Int((rgb.redComponent * 255).rounded()), 0), 255)
        /// Quantized 8-bit green channel.
        let green = min(max(Int((rgb.greenComponent * 255).rounded()), 0), 255)
        /// Quantized 8-bit blue channel.
        let blue = min(max(Int((rgb.blueComponent * 255).rounded()), 0), 255)
        return String(format: "#%02X%02X%02X%02X", red, green, blue, alpha)
    }

    // MARK: - HTML Normalization

    /// Strips clipboard boundary comments and transient `id` / `nonce` / `data-*` attributes from HTML
    /// while preserving markup tags, inline styles, links, media sources, and visible text.
    /// - Parameters:
    ///   - rawData: Raw HTML bytes captured from the pasteboard.
    ///   - textContent: Plain-text companion extracted alongside the HTML, when present.
    /// - Returns: Canonical UTF-8 payload, or `rawData` if UTF-8 decoding fails.
    private static func normalizedHTMLPayload(rawData: Data, textContent: String?) -> Data {
        guard let rawHTML = String(data: rawData, encoding: .utf8) else {
            return rawData
        }
        /// HTML stripped of comments and volatile per-copy runtime attributes.
        let withoutComments = rawHTML.replacing(htmlCommentPattern, with: "")
        /// HTML stripped of ephemeral attributes while keeping semantic markup and URLs intact.
        let withoutVolatileAttrs = withoutComments.replacing(volatileHTMLAttributePattern, with: "")
        /// Trimmed HTML with unified LF line endings.
        let canonicalHTML = normalizeLineEndings(in: withoutVolatileAttrs)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        /// Canonical plain text paired with the markup.
        let canonicalText = normalizeLineEndings(in: textContent ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        /// Combined plain-text and canonical-markup buffer.
        var payload = Data(canonicalText.utf8)
        payload.append(fieldSeparator)
        payload.append(Data(canonicalHTML.utf8))
        return payload
    }

    // MARK: - Helpers

    /// Converts CRLF and CR line breaks into LF for deterministic hashing.
    /// - Parameter text: Input string with arbitrary line endings.
    /// - Returns: String using `\n` exclusively.
    private static func normalizeLineEndings(in text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// Formats a `SHA256Digest` as a 64-character lowercase hexadecimal string.
    /// - Parameter digest: Finalized SHA-256 digest.
    /// - Returns: Lowercase hex string.
    private static func sha256Hex(from digest: SHA256Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
