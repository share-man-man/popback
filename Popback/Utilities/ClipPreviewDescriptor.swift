import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// Canonical identifiers for every built-in clip previewer and the default fallback previewer.
enum ClipPreviewerID: String, Equatable, Hashable, CaseIterable, Sendable {
    /// Plain text and code previewer with inline editing support.
    case plainText = "popback.previewer.plainText"
    /// Rich text (RTF) previewer supporting formatted and plain-text views.
    case richText = "popback.previewer.richText"
    /// HTML markup previewer supporting rendered and source views.
    case html = "popback.previewer.html"
    /// Zoomable bitmap image previewer.
    case image = "popback.previewer.image"
    /// Structured URL/link inspector previewer.
    case link = "popback.previewer.link"
    /// Single local file or folder previewer.
    case singleFile = "popback.previewer.singleFile"
    /// Multi-file Finder file-group previewer with per-file switching.
    case fileGroup = "popback.previewer.fileGroup"
    /// Compact color swatch & multi-format inspector previewer.
    case color = "popback.previewer.color"
    /// Generic fallback previewer used whenever no specialized previewer matches.
    case defaultFallback = "popback.previewer.defaultFallback"
}

/// Shared display modes for rich-text clips inside `RichTextClipPreviewer`.
enum RichTextPreviewMode: String, Equatable, Hashable, CaseIterable, Sendable {
    /// Displays the formatted `NSAttributedString` from RTF bytes.
    case formatted
    /// Displays the plain-text string representation.
    case plainText
}

/// Shared display modes for HTML clips inside `HTMLClipPreviewer`.
enum HTMLPreviewMode: String, Equatable, Hashable, CaseIterable, Sendable {
    /// Displays locally sanitized rendered HTML.
    case rendered
    /// Displays raw HTML markup in a monospaced code view.
    case source
}

/// Pure selection model managing which member file is active inside a File Group preview.
struct FileGroupSelectionState: Equatable, Sendable {
    /// Ordered file URLs belonging to the current File Group clip.
    let urls: [URL]
    /// Zero-based index of the currently previewed file within `urls`.
    private(set) var selectedIndex: Int

    /// Initializes selection state clamped to the valid range for `urls`.
    /// - Parameters:
    ///   - urls: Ordered file URLs in the group.
    ///   - selectedIndex: Initial index to select (defaults to `0`).
    init(urls: [URL], selectedIndex: Int = 0) {
        self.urls = urls
        if urls.isEmpty {
            self.selectedIndex = 0
        } else {
            self.selectedIndex = min(max(selectedIndex, 0), urls.count - 1)
        }
    }

    /// Currently active file URL, or `nil` when `urls` is empty.
    var selectedURL: URL? {
        guard urls.indices.contains(selectedIndex) else { return nil }
        return urls[selectedIndex]
    }

    /// Whether stepping to the previous file is possible.
    var canSelectPrevious: Bool {
        selectedIndex > 0 && !urls.isEmpty
    }

    /// Whether stepping to the next file is possible.
    var canSelectNext: Bool {
        selectedIndex + 1 < urls.count
    }

    /// Moves selection to the previous file when not already at index `0`.
    /// - Returns: `true` if the active index changed.
    @discardableResult
    mutating func selectPrevious() -> Bool {
        guard canSelectPrevious else { return false }
        selectedIndex -= 1
        return true
    }

    /// Moves selection to the next file when not already at the last file.
    /// - Returns: `true` if the active index changed.
    @discardableResult
    mutating func selectNext() -> Bool {
        guard canSelectNext else { return false }
        selectedIndex += 1
        return true
    }

    /// Selects a specific file index within the group, clamping out-of-range indices safely.
    /// - Parameter index: Target zero-based file index.
    mutating func select(index: Int) {
        guard !urls.isEmpty else {
            selectedIndex = 0
            return
        }
        selectedIndex = min(max(index, 0), urls.count - 1)
    }

    /// Detects duplicate filenames in `urls` so rows can disambiguate them with parent directory names.
    var duplicateFilenames: Set<String> {
        /// Frequency table mapping each filename to its occurrence count.
        var counts: [String: Int] = [:]
        for url in urls {
            counts[url.lastPathComponent, default: 0] += 1
        }
        return Set(counts.compactMap { $0.value > 1 ? $0.key : nil })
    }
}

/// Shared heuristic deciding whether a text clip should be displayed in a monospaced code font.
enum TextCodeDetector {
    /// Tokens commonly appearing in source code, scripts, and structured config snippets.
    private static let codeIndicators: [String] = [
        "func ", "var ", "let ", "class ", "struct ", "enum ", "protocol ",
        "import ", "def ", "return ", "if ", "for ", "{", "}", "=>", "->", "();", "//", "/*"
    ]

    /// Inspects the leading prefix of `text` to decide whether monospaced formatting fits best.
    /// - Parameters:
    ///   - text: Text payload to inspect.
    ///   - sampleLimit: Maximum leading characters examined (defaults to `2000`).
    /// - Returns: `true` when code syntax indicators are found.
    static func isCodeLike(_ text: String, sampleLimit: Int = 2000) -> Bool {
        /// Bounded prefix preventing slow scans on megabyte-scale text clips.
        let sample = text.prefix(sampleLimit)
        return codeIndicators.contains { sample.contains($0) }
    }
}

/// Parsed color components and copy-ready formats for `ColorClipPreviewer`.
struct ColorRepresentation: Equatable, Sendable {
    /// Uppercase `#RRGGBB` string.
    let hex: String
    /// Red channel in `0...255`.
    let red: Int
    /// Green channel in `0...255`.
    let green: Int
    /// Blue channel in `0...255`.
    let blue: Int
    /// Hue in degrees (`0...360`).
    let hue: Int
    /// HSL saturation percentage (`0...100`).
    let hslSaturation: Int
    /// HSL lightness percentage (`0...100`).
    let lightness: Int
    /// HSB/HSV saturation percentage (`0...100`).
    let hsbSaturation: Int
    /// HSB/HSV brightness percentage (`0...100`).
    let brightness: Int
    /// WCAG relative luminance in `0...1`, used to select crisp light or dark foreground text.
    let relativeLuminance: Double

    /// Parses a 6-digit hex color string (with or without leading `#`) into all color formats.
    /// - Parameter hexString: Raw hex string such as `"#168485"` or `"168485"`.
    init?(hexString: String) {
        /// Trimmed hexadecimal digits without `#`.
        let cleaned = hexString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }

        /// 8-bit sRGB channels.
        let rInt = Int((value >> 16) & 0xFF)
        let gInt = Int((value >> 8) & 0xFF)
        let bInt = Int(value & 0xFF)

        /// Normalized sRGB channels in `0...1`.
        let r = Double(rInt) / 255.0
        let g = Double(gInt) / 255.0
        let b = Double(bInt) / 255.0

        /// Channel extrema for HSL/HSB conversion.
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC

        /// Hue in degrees.
        let hueDegrees: Double
        if delta == 0 {
            hueDegrees = 0
        } else if maxC == r {
            hueDegrees = 60.0 * (((g - b) / delta).truncatingRemainder(dividingBy: 6.0))
        } else if maxC == g {
            hueDegrees = 60.0 * (((b - r) / delta) + 2.0)
        } else {
            hueDegrees = 60.0 * (((r - g) / delta) + 4.0)
        }
        /// Normalized non-negative hue in `0..<360`.
        let normalizedHue = hueDegrees < 0 ? hueDegrees + 360.0 : hueDegrees

        /// HSL lightness and saturation.
        let l = (maxC + minC) / 2.0
        let hslS: Double = delta == 0 ? 0 : delta / (1.0 - abs(2.0 * l - 1.0))

        /// HSB brightness and saturation.
        let hsbB = maxC
        let hsbS: Double = maxC == 0 ? 0 : delta / maxC

        /// Linearizes a single sRGB channel per WCAG 2.1 specification.
        func linearize(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        /// WCAG relative luminance in `0...1`.
        let luminance = 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)

        self.hex = "#\(cleaned)"
        self.red = rInt
        self.green = gInt
        self.blue = bInt
        self.hue = Int(normalizedHue.rounded()) % 360
        self.hslSaturation = Int((hslS * 100.0).rounded())
        self.lightness = Int((l * 100.0).rounded())
        self.hsbSaturation = Int((hsbS * 100.0).rounded())
        self.brightness = Int((hsbB * 100.0).rounded())
        self.relativeLuminance = luminance
    }

    /// CSS `rgb(...)` formatted representation.
    var rgbString: String { "rgb(\(red), \(green), \(blue))" }
    /// CSS `hsl(...)` formatted representation.
    var hslString: String { "hsl(\(hue), \(hslSaturation)%, \(lightness)%)" }
    /// HSB/HSV formatted representation.
    var hsbString: String { "hsb(\(hue)°, \(hsbSaturation)%, \(brightness)%)" }
    /// Whether dark text provides stronger contrast over this color swatch than white text.
    var prefersDarkForeground: Bool {
        relativeLuminance > DesignTokens.Card.darkForegroundLuminanceThreshold
    }
}

/// Preview rendering category determined for a local file URL on disk.
enum FilePreviewCategory: Equatable, Sendable {
    /// Target path no longer exists on disk.
    case missing
    /// Application bundle (`.app`) or macOS package bundle.
    case applicationBundle
    /// Regular directory containing child files/folders.
    case folder
    /// Bitmap or vector image supported by AppKit / ImageIO.
    case image
    /// PDF document rendered natively via `PDFKit`.
    case pdf
    /// Audio or video media file rendered via `AVKit`.
    case audioVideo
    /// Rich Text document (`.rtf` / `.rtfd`).
    case richText
    /// Source code, config, JSON, XML, plist, or script displayed in monospaced text.
    case textCode
    /// Plain text or prose document displayed in proportional text.
    case textProse
    /// Any other local file shown with a Quick Look thumbnail and rich metadata card.
    case genericFile

    /// Additional lowercase filename extensions treated as monospaced code/text even when UTType is generic.
    private static let extraCodeExtensions: Set<String> = [
        "ts", "tsx", "jsx", "mjs", "cjs", "mts", "cts",
        "swift", "kt", "kts", "rs", "go", "rb", "py", "php", "java", "cs", "cpp", "cc", "cxx", "hpp", "h", "m", "mm",
        "sh", "zsh", "bash", "fish", "toml", "yaml", "yml", "ini", "conf", "env", "xcconfig",
        "sql", "graphql", "gql", "dockerfile", "makefile", "gradle", "lock", "log", "csv", "tsv", "css", "scss", "less"
    ]

    /// Classifies a local file URL by inspecting disk existence, package/directory flags, and UTType.
    /// - Parameter url: Local file URL to inspect.
    /// - Returns: The resolved `FilePreviewCategory`.
    static func classify(url: URL) -> FilePreviewCategory {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .missing
        }
        /// Resource attributes distinguishing regular folders, packages, and content types.
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .contentTypeKey])
        /// Whether the URL is a directory on disk.
        let isDirectory = values?.isDirectory ?? false
        /// Whether macOS treats the URL as a single package bundle (such as `.app`, `.rtfd`, `.pages`).
        let isPackage = values?.isPackage ?? false
        /// Uniform type resolved from filesystem metadata or filename extension.
        let utType = values?.contentType ?? UTType(filenameExtension: url.pathExtension)

        return classify(
            pathExtension: url.pathExtension,
            isDirectory: isDirectory,
            isPackage: isPackage,
            contentType: utType
        )
    }

    /// Pure classification helper accepting pre-extracted metadata for deterministic unit testing.
    /// - Parameters:
    ///   - pathExtension: File extension without leading dot.
    ///   - isDirectory: Whether the filesystem entry is a directory.
    ///   - isPackage: Whether macOS treats the entry as a package bundle.
    ///   - contentType: Resolved `UTType`, if known.
    /// - Returns: The resolved `FilePreviewCategory`.
    static func classify(
        pathExtension: String,
        isDirectory: Bool,
        isPackage: Bool,
        contentType: UTType?
    ) -> FilePreviewCategory {
        /// Lowercased extension for case-insensitive comparisons.
        let ext = pathExtension.lowercased()

        if ext == "rtf" || ext == "rtfd" || contentType?.conforms(to: .rtf) == true || contentType?.conforms(to: .rtfd) == true {
            return .richText
        }
        if isDirectory {
            if isPackage || ext == "app" || contentType?.conforms(to: .applicationBundle) == true {
                return .applicationBundle
            }
            return .folder
        }
        if let contentType {
            if contentType.conforms(to: .image) { return .image }
            if contentType.conforms(to: .pdf) { return .pdf }
            if contentType.conforms(to: .audiovisualContent) { return .audioVideo }
            if contentType.conforms(to: .sourceCode)
                || contentType.conforms(to: .json)
                || contentType.conforms(to: .xml)
                || contentType.conforms(to: .propertyList)
                || contentType.conforms(to: .yaml)
                || contentType.conforms(to: .script)
                || contentType.conforms(to: .log) {
                return .textCode
            }
            if contentType.conforms(to: .text) {
                return extraCodeExtensions.contains(ext) ? .textCode : .textProse
            }
        }
        if extraCodeExtensions.contains(ext) {
            return .textCode
        }
        if ext == "md" || ext == "markdown" || ext == "txt" {
            return .textProse
        }
        return .genericFile
    }
}

/// Pure routing, sizing, and HTML sanitization helpers shared across previewers and unit tests.
enum ClipPreviewRouting {
    /// Resolves the canonical built-in `ClipPreviewerID` for `item`, always falling back to `.defaultFallback`.
    /// - Parameter item: Clipboard history item to route.
    /// - Returns: The matched specialized previewer ID, or `.defaultFallback`.
    @MainActor
    static func resolveBuiltInPreviewerID(for item: ClipboardItem) -> ClipPreviewerID {
        switch item.contentType {
        case .image:
            return .image
        case .color:
            if let hex = item.textContent, ColorRepresentation(hexString: hex) != nil {
                return .color
            }
            return .defaultFallback
        case .url:
            if let text = item.textContent, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .link
            }
            return .defaultFallback
        case .fileURL:
            guard let files = FileClip(data: item.rawData) else {
                return .defaultFallback
            }
            return files.urls.count > 1 ? .fileGroup : .singleFile
        case .richText:
            return .richText
        case .html:
            return .html
        case .plainText:
            return .plainText
        case .unknown:
            return .defaultFallback
        }
    }

    /// Computes a comfortable popover size tailored to text length and line count instead of one fixed giant box.
    /// - Parameters:
    ///   - text: Text string to be previewed.
    ///   - maxSize: Maximum bubble size allowed on the current screen.
    /// - Returns: Preferred `(width, height)` clamped to `maxSize`.
    static func preferredTextBubbleSize(for text: String, maxSize: CGSize) -> CGSize {
        /// Split text into lines to estimate natural vertical and horizontal proportions.
        let lines = text.components(separatedBy: .newlines)
        /// Character length of the longest line.
        let longestLine = lines.map(\.count).max() ?? 0
        /// Total character count.
        let charCount = text.count
        /// Total line count.
        let lineCount = max(lines.count, 1)

        /// Ideal width scaling smoothly from compact notes up to wide code/logs.
        let desiredWidth: CGFloat
        if longestLine <= 48 && charCount <= 220 {
            desiredWidth = 460
        } else if longestLine <= 72 && charCount <= 600 {
            desiredWidth = 580
        } else {
            desiredWidth = 760
        }

        /// Estimated wrapped line count based on approximate characters per line at 14pt font.
        let approxCharsPerLine = max(36, Int((desiredWidth - 48) / 8.2))
        let estimatedWrappedLines = lines.reduce(0) { total, line in
            total + max(1, Int(ceil(Double(max(line.count, 1)) / Double(approxCharsPerLine))))
        }
        /// Estimated vertical chrome (toolbar + footer + insets) plus rendered line height.
        let chromeHeight = DesignTokens.QuickLook.toolbarHeight + DesignTokens.QuickLook.footerHeight + 48
        let desiredHeight = chromeHeight + CGFloat(max(lineCount, estimatedWrappedLines)) * 23

        return CGSize(
            width: min(max(desiredWidth, 420), maxSize.width),
            height: min(max(desiredHeight, 260), min(maxSize.height, 580))
        )
    }

    /// Computes a fitted popover size for an image of pixel/point size `imageSize` without wasted margins.
    /// - Parameters:
    ///   - imageSize: Natural dimensions of the image.
    ///   - maxSize: Maximum bubble size allowed on the current screen.
    ///   - fitMargin: Breathing margin around the image inside the zoom scroll view.
    /// - Returns: Fitted popover dimensions clamped within `[minImageBubbleSize, maxSize]`.
    static func preferredImageBubbleSize(
        imageSize: CGSize,
        maxSize: CGSize,
        fitMargin: CGFloat = 16
    ) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGSize(
                width: min(640, maxSize.width),
                height: min(440, maxSize.height)
            )
        }
        /// Fixed vertical height occupied by toolbar, footer, and hairline dividers.
        let chromeHeight = DesignTokens.QuickLook.toolbarHeight + DesignTokens.QuickLook.footerHeight + 2
        /// Horizontal and vertical margins inside the image canvas.
        let totalMargin = fitMargin * 2
        /// Maximum dimensions available for the image itself.
        let maxContentWidth = max(120, maxSize.width - totalMargin)
        let maxContentHeight = max(120, maxSize.height - chromeHeight - totalMargin)
        /// Scale keeping the image at or below 100% while fitting inside the available viewport.
        let scale = min(1, maxContentWidth / imageSize.width, maxContentHeight / imageSize.height)
        /// Desired bubble dimensions around the scaled image.
        let width = imageSize.width * scale + totalMargin
        let height = imageSize.height * scale + totalMargin + chromeHeight
        /// Floor dimensions ensuring toolbar controls never crowd or clip.
        let minSize = DesignTokens.QuickLook.minImageBubbleSize

        return CGSize(
            width: min(max(width, minSize.width), maxSize.width),
            height: min(max(height, minSize.height), maxSize.height)
        )
    }

    /// Removes active tags and external network references from clipboard HTML so local rendering
    /// stays instant, private, and never triggers outbound requests.
    /// - Parameter html: Raw HTML snippet copied to the clipboard.
    /// - Returns: Locally safe HTML string suitable for `NSAttributedString` rendering.
    static func sanitizeHTMLForOfflinePreview(_ html: String) -> String {
        /// Working copy stripped of scripts, iframes, external stylesheets, and remote image URLs.
        var cleaned = html
        /// Patterns for active or remote-loading HTML tags/attributes.
        let patterns: [(pattern: String, replacement: String)] = [
            ("(?is)<script\\b[^>]*>.*?</script>", ""),
            ("(?is)<iframe\\b[^>]*>.*?</iframe>", ""),
            ("(?is)<object\\b[^>]*>.*?</object>", ""),
            ("(?is)<embed\\b[^>]*>", ""),
            ("(?is)<link\\b[^>]*>", ""),
            ("(?is)<img\\b[^>]*src\\s*=\\s*[\"']https?://[^>]*>", ""),
        ]
        for entry in patterns {
            cleaned = cleaned.replacingOccurrences(
                of: entry.pattern,
                with: entry.replacement,
                options: .regularExpression
            )
        }
        return cleaned
    }
}

/// Pure math and gesture-routing helpers for mouse-wheel and trackpad-pinch image zooming.
enum ImageZoomGesture {
    /// Scroll-wheel zoom sensitivity for high-resolution trackpad gestures.
    private static let preciseWheelSensitivity: CGFloat = 0.012
    /// Scroll-wheel zoom sensitivity for discrete notched mouse wheels.
    private static let discreteWheelSensitivity: CGFloat = 0.085
    /// Upper/lower bound on per-event logarithmic zoom step to prevent jumpy spins.
    private static let maxWheelLogStep: CGFloat = 0.45
    /// Upper/lower bound on per-event pinch magnification delta.
    private static let maxPinchLogStep: CGFloat = 0.60
    /// Modifier keys that switch trackpad two-finger scrolling into zoom mode.
    static let zoomModifiers: NSEvent.ModifierFlags = [.command, .option, .control]

    /// Computes the zoom scale multiplier for a scroll-wheel event, or `nil` when the event should pan instead.
    /// - Parameters:
    ///   - deltaY: Vertical scroll delta (`NSEvent.scrollingDeltaY`).
    ///   - hasPreciseScrollingDeltas: `true` for continuous trackpad scrolling, `false` for discrete mouse wheels.
    ///   - modifiers: Active modifier flags on the scroll event.
    /// - Returns: Positive zoom multiplier when the event should zoom, or `nil` when it should pan/scroll.
    static func wheelZoomFactor(
        deltaY: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        modifiers: NSEvent.ModifierFlags
    ) -> CGFloat? {
        /// Whether any zoom modifier (`⌘`, `⌥`, or `⌃`) is held.
        let hasZoomModifier = !modifiers.intersection(zoomModifiers).isEmpty
        // Discrete mouse wheels zoom directly over images (drag pans); trackpad two-finger scroll pans unless a zoom modifier is held.
        guard hasZoomModifier || !hasPreciseScrollingDeltas else {
            return nil
        }
        guard deltaY != 0 else { return nil }
        /// Sensitivity calibrated separately for notched wheels vs precise trackpad deltas.
        let sensitivity = hasPreciseScrollingDeltas ? preciseWheelSensitivity : discreteWheelSensitivity
        /// Clamped exponential step guaranteeing smooth, bounded zoom transitions.
        let exponent = min(max(deltaY * sensitivity, -maxWheelLogStep), maxWheelLogStep)
        return exp(exponent)
    }

    /// Computes a symmetric, strictly positive zoom multiplier from a trackpad pinch delta (`NSEvent.magnification`).
    /// - Parameter magnificationDelta: Incremental pinch delta reported by AppKit.
    /// - Returns: Zoom multiplier (`> 1` zooms in, `< 1` zooms out).
    static func pinchZoomFactor(magnificationDelta: CGFloat) -> CGFloat {
        /// Clamped exponent ensuring pinch-in followed by equal pinch-out returns to the original scale.
        let clamped = min(max(magnificationDelta, -maxPinchLogStep), maxPinchLogStep)
        return exp(clamped)
    }
}
