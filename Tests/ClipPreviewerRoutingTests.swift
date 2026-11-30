import Foundation
import Testing
import UniformTypeIdentifiers

/// Verifies previewer routing (specialized + default fallback), File Group switching state,
/// color conversions, local file classification, and offline HTML sanitization.
struct ClipPreviewerRoutingTests {

    /// Creates an in-memory `ClipboardItem` fixture for routing assertions.
    /// - Parameters:
    ///   - type: Clipboard content type.
    ///   - rawData: Raw payload bytes.
    ///   - textContent: Optional text representation.
    @MainActor
    private func makeItem(
        type: ContentType,
        rawData: Data = Data(),
        textContent: String? = nil
    ) -> ClipboardItem {
        ClipboardItem(
            contentType: type,
            rawData: rawData,
            textContent: textContent,
            contentHash: UUID().uuidString
        )
    }

    @Test("Routes every supported card type to its specialized previewer and unknown/malformed clips to fallback")
    @MainActor
    func routesAllCardTypesAndFallback() {
        /// Plain text clip.
        let plain = makeItem(type: .plainText, rawData: Data("Hello".utf8), textContent: "Hello")
        /// Rich text clip.
        let rtf = makeItem(type: .richText, rawData: Data("{\\rtf1 Hello}".utf8), textContent: "Hello")
        /// HTML clip.
        let html = makeItem(type: .html, rawData: Data("<p>Hello</p>".utf8), textContent: "Hello")
        /// Image clip.
        let image = makeItem(type: .image, rawData: Data([0x89, 0x50, 0x4E, 0x47]))
        /// Valid link clip.
        let link = makeItem(type: .url, rawData: Data("https://apple.com".utf8), textContent: "https://apple.com")
        /// Valid hex color clip.
        let color = makeItem(type: .color, rawData: Data("#168485".utf8), textContent: "#168485")
        /// Single file reference clip.
        let singleFile = makeItem(type: .fileURL, rawData: Data("file:///etc/hosts".utf8), textContent: "hosts")
        /// Multi-file Finder file group clip.
        let fileGroupData = Data("file:///System/Applications/Notes.app\nfile:///System/Applications/TextEdit.app".utf8)
        let fileGroup = makeItem(type: .fileURL, rawData: fileGroupData, textContent: "Notes.app\nTextEdit.app")
        /// Unknown clip must route to fallback.
        let unknown = makeItem(type: .unknown, rawData: Data("opaque".utf8), textContent: nil)
        /// Malformed color and malformed fileURL also gracefully route to fallback.
        let badColor = makeItem(type: .color, rawData: Data("not-a-color".utf8), textContent: "not-a-color")
        let badFile = makeItem(type: .fileURL, rawData: Data("not a valid file url".utf8), textContent: "broken")

        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: plain) == .plainText)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: rtf) == .richText)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: html) == .html)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: image) == .image)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: link) == .link)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: color) == .color)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: singleFile) == .singleFile)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: fileGroup) == .fileGroup)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: unknown) == .defaultFallback)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: badColor) == .defaultFallback)
        #expect(ClipPreviewRouting.resolveBuiltInPreviewerID(for: badFile) == .defaultFallback)
    }

    @Test("FileGroupSelectionState switches files cleanly, clamps bounds, and detects duplicate names")
    func fileGroupSelectionNavigation() {
        /// Ordered file URLs including two files sharing the same filename in different folders.
        let urls = [
            URL(fileURLWithPath: "/tmp/a/README.md"),
            URL(fileURLWithPath: "/tmp/b/logo.png"),
            URL(fileURLWithPath: "/tmp/c/README.md"),
        ]
        var state = FileGroupSelectionState(urls: urls)

        #expect(state.selectedIndex == 0)
        #expect(state.selectedURL == urls[0])
        #expect(state.canSelectPrevious == false)
        #expect(state.canSelectNext == true)
        #expect(state.duplicateFilenames == ["README.md"])

        // Stepping backwards at index 0 is a safe no-op.
        #expect(state.selectPrevious() == false)
        #expect(state.selectedIndex == 0)

        // Step forward through every member file.
        #expect(state.selectNext() == true)
        #expect(state.selectedIndex == 1)
        #expect(state.selectedURL == urls[1])
        #expect(state.canSelectPrevious == true)
        #expect(state.canSelectNext == true)

        #expect(state.selectNext() == true)
        #expect(state.selectedIndex == 2)
        #expect(state.selectedURL == urls[2])
        #expect(state.canSelectNext == false)

        // Stepping past the end is a safe no-op.
        #expect(state.selectNext() == false)
        #expect(state.selectedIndex == 2)

        // Direct selection clamps out-of-range indices.
        state.select(index: 99)
        #expect(state.selectedIndex == 2)
        state.select(index: -5)
        #expect(state.selectedIndex == 0)
    }

    @Test("ColorRepresentation accurately converts HEX to RGB, HSL, HSB, and luminance")
    func colorRepresentationConversion() throws {
        /// Deep teal showcase color `#168485`.
        let teal = try #require(ColorRepresentation(hexString: "#168485"))
        #expect(teal.hex == "#168485")
        #expect(teal.red == 22)
        #expect(teal.green == 132)
        #expect(teal.blue == 133)
        #expect(teal.rgbString == "rgb(22, 132, 133)")
        #expect(teal.prefersDarkForeground == false)

        /// Pure white prefers dark foreground contrast.
        let white = try #require(ColorRepresentation(hexString: "ffffff"))
        #expect(white.hex == "#FFFFFF")
        #expect(white.prefersDarkForeground == true)
        #expect(white.lightness == 100)
        #expect(white.brightness == 100)

        /// Invalid hex fails parsing cleanly.
        #expect(ColorRepresentation(hexString: "#12345") == nil)
        #expect(ColorRepresentation(hexString: "not-hex") == nil)
    }

    @Test("FilePreviewCategory classifies images, PDFs, media, code, prose, folders, and apps")
    func classifiesLocalFiles() {
        #expect(FilePreviewCategory.classify(pathExtension: "png", isDirectory: false, isPackage: false, contentType: .png) == .image)
        #expect(FilePreviewCategory.classify(pathExtension: "pdf", isDirectory: false, isPackage: false, contentType: .pdf) == .pdf)
        #expect(FilePreviewCategory.classify(pathExtension: "mp4", isDirectory: false, isPackage: false, contentType: .mpeg4Movie) == .audioVideo)
        #expect(FilePreviewCategory.classify(pathExtension: "swift", isDirectory: false, isPackage: false, contentType: .swiftSource) == .textCode)
        #expect(FilePreviewCategory.classify(pathExtension: "txt", isDirectory: false, isPackage: false, contentType: .plainText) == .textProse)
        #expect(FilePreviewCategory.classify(pathExtension: "rtf", isDirectory: false, isPackage: false, contentType: .rtf) == .richText)
        #expect(FilePreviewCategory.classify(pathExtension: "app", isDirectory: true, isPackage: true, contentType: .applicationBundle) == .applicationBundle)
        #expect(FilePreviewCategory.classify(pathExtension: "", isDirectory: true, isPackage: false, contentType: .folder) == .folder)
        #expect(FilePreviewCategory.classify(pathExtension: "bin", isDirectory: false, isPackage: false, contentType: .data) == .genericFile)
    }

    @Test("Sanitizes active tags and remote image references out of clipboard HTML")
    func sanitizesHTMLForOfflinePreview() {
        /// Clipboard HTML containing scripts, tracking pixels, and safe inline markup.
        let unsafe = """
        <div><h1>Title</h1><script>alert(1)</script><img src="https://tracker.example/p.gif"><p>Safe</p></div>
        """
        /// Locally safe HTML emitted for offline rendering.
        let cleaned = ClipPreviewRouting.sanitizeHTMLForOfflinePreview(unsafe)

        #expect(!cleaned.contains("<script"))
        #expect(!cleaned.contains("tracker.example"))
        #expect(cleaned.contains("<h1>Title</h1>"))
        #expect(cleaned.contains("<p>Safe</p>"))
    }

    @Test("Text bubble sizing stays compact for short notes and expands for long logs")
    func sizesTextBubblesProportionally() {
        /// Maximum screen budget.
        let budget = CGSize(width: 960, height: 680)
        /// Short 4-line note.
        let shortSize = ClipPreviewRouting.preferredTextBubbleSize(for: "Release checklist\nVerify build\nWrite notes", maxSize: budget)
        /// Long 40-line log output.
        let longText = Array(repeating: "SwiftCompile Popback/Views/ClipboardQuickLookView.swift --strict-concurrency=complete", count: 40).joined(separator: "\n")
        let longSize = ClipPreviewRouting.preferredTextBubbleSize(for: longText, maxSize: budget)

        #expect(shortSize.width < longSize.width)
        #expect(shortSize.height < longSize.height)
        #expect(shortSize.width <= 520)
        #expect(longSize.height <= budget.height)
    }

    @Test("ImageZoomGesture supports direct mouse wheel, modifier trackpad scroll, and symmetric pinch")
    func imageZoomGestureCalculations() throws {
        // Discrete mouse wheel zooms directly without modifier keys.
        let mouseZoomIn = try #require(
            ImageZoomGesture.wheelZoomFactor(deltaY: 2, hasPreciseScrollingDeltas: false, modifiers: [])
        )
        let mouseZoomOut = try #require(
            ImageZoomGesture.wheelZoomFactor(deltaY: -2, hasPreciseScrollingDeltas: false, modifiers: [])
        )
        #expect(mouseZoomIn > 1.0)
        #expect(mouseZoomOut < 1.0)

        // Trackpad two-finger scroll without modifiers pans instead of zooming.
        #expect(ImageZoomGesture.wheelZoomFactor(deltaY: 8, hasPreciseScrollingDeltas: true, modifiers: []) == nil)

        // Trackpad scroll with Command, Option, or Control zooms.
        #expect(ImageZoomGesture.wheelZoomFactor(deltaY: 8, hasPreciseScrollingDeltas: true, modifiers: .command) != nil)
        #expect(ImageZoomGesture.wheelZoomFactor(deltaY: 8, hasPreciseScrollingDeltas: true, modifiers: .option) != nil)
        #expect(ImageZoomGesture.wheelZoomFactor(deltaY: 8, hasPreciseScrollingDeltas: true, modifiers: .control) != nil)

        // Pinch zoom is symmetric and stays strictly positive even for extreme deltas.
        let pinchIn = ImageZoomGesture.pinchZoomFactor(magnificationDelta: 0.25)
        let pinchOut = ImageZoomGesture.pinchZoomFactor(magnificationDelta: -0.25)
        #expect(abs(pinchIn * pinchOut - 1.0) < 0.0001)
        #expect(ImageZoomGesture.pinchZoomFactor(magnificationDelta: -5.0) > 0)
    }
}
