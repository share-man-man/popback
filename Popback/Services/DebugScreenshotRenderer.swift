// Modified for Popback on 2026-11-30. SPDX-License-Identifier: GPL-3.0-only
#if DEBUG
import AppKit
import Foundation
import SwiftData
import SwiftUI

/// Renders deterministic 2x Retina README and onboarding screenshots directly from `DebugDemoSeeder`.
@MainActor
enum DebugScreenshotRenderer {

    /// Output filenames and point dimensions matching README embeds and onboarding preview assets.
    private enum Spec {
        /// Output pixel scale factor matching `@2x` asset catalog imagesets.
        static let pixelScale = 2
        /// History panel screenshot filename.
        static let historyFilename = "history.png"
        /// Clip Queue screenshot filename.
        static let clipQueueFilename = "clip-queue.png"
        /// Quick Look preview screenshot filename.
        static let quickLookFilename = "quick-look.png"
        /// Point size for `history.png` (2280x600 px at 2x).
        static let historySize = CGSize(width: 1140, height: 300)
        /// Point size for `clip-queue.png` (640x370 px at 2x).
        static let clipQueueSize = CGSize(width: 320, height: 185)
        /// Point size for `quick-look.png` (900x520 px at 2x, matching 1.73:1 aspect ratio with room for toolbar controls).
        static let quickLookSize = CGSize(width: 450, height: 260)
        /// Offscreen coordinates keeping the temporary capture window outside visible displays.
        static let offscreenOrigin = CGPoint(x: -4500, y: -2000)
        /// Async settle delay letting SwiftUI `.task` loaders and AppKit views finish laying out on `@MainActor`.
        static let layoutSettleDuration: Duration = .milliseconds(600)
        /// Fixed English locale ensuring consistent labels regardless of host system language.
        static let locale = Locale(identifier: "en")
    }

    /// Errors raised if demo fixtures fail to seed or rasterization produces no PNG bytes.
    enum RenderError: LocalizedError {
        /// A required demo fixture was missing after seeding.
        case missingFixture(String)
        /// AppKit bitmap or PNG encoding failed.
        case pngEncodingFailed(String)

        var errorDescription: String? {
            switch self {
            case .missingFixture(let name):
                return "Missing required demo fixture: \(name)"
            case .pngEncodingFailed(let filename):
                return "Failed to encode screenshot PNG: \(filename)"
            }
        }
    }

    /// Renders `history.png`, `clip-queue.png`, and `quick-look.png` into `outputDirectory`.
    /// - Parameter outputDirectory: Destination folder receiving the rendered PNG files.
    static func renderAll(to outputDirectory: URL) async throws {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        /// Ephemeral UserDefaults suite isolating screenshots from local dev preferences.
        let suiteName = "io.github.share-man-man.popback.screenshot.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        /// In-memory SwiftData container keeping disk databases untouched.
        let schema = Schema([
            ClipboardItem.self,
            Pinboard.self,
            PinboardEntry.self,
            ExcludedApp.self,
        ])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)]
        )

        // Seed deterministic English demo items and pinboards.
        try DebugDemoSeeder.seed(into: container.mainContext, now: Date())
        ThumbnailImageCache.clear()
        ClipMetadata.clear()

        /// Seeded demo clips indexed by fixed ID for screenshot assembly.
        let allItems = try container.mainContext.fetch(FetchDescriptor<ClipboardItem>())
        let itemsByID = Dictionary(uniqueKeysWithValues: allItems.map { ($0.id, $0) })

        /// Ordered top four demo clips showcased in History and Clip Queue.
        let showcaseItems = DebugDemoSeeder.DemoID.showcaseClipIDs.compactMap { itemsByID[$0] }
        guard showcaseItems.count == DebugDemoSeeder.DemoID.showcaseClipIDs.count else {
            throw RenderError.missingFixture("showcaseClipIDs")
        }
        guard let quickLookItem = itemsByID[DebugDemoSeeder.DemoID.quickLookClipID] else {
            throw RenderError.missingFixture("quickLookClipID")
        }

        // Pre-populate thumbnail cache so image cards and queue rows render on their first frame.
        for item in showcaseItems where item.contentType == .image {
            _ = ThumbnailImageCache.image(for: item)
        }

        /// Dedicated app state with default card colors and clean selection state.
        let appState = AppState(cardColors: CardColors(defaults: isolatedDefaults))
        appState.directPastePermission.assumePermissionGrantedForPreview()
        appState.selectedTab = .history
        appState.searchState.selectedIndex = 0
        appState.clipQueue.loadPreviewItems(showcaseItems)

        // 1. Render History panel screenshot (Light mode, 2280x600 @2x).
        /// Warm ivory window backing matched to Popback's light mode palette.
        let lightBacking = Color(red: 0.961, green: 0.953, blue: 0.941)
        /// History panel root view matching Popback's live panel chrome.
        let historyView = HistoryPanelView()
            .environment(appState)
            .modelContainer(container)
            .environment(\.locale, Spec.locale)
            .defaultAppStorage(isolatedDefaults)
            .frame(width: Spec.historySize.width, height: Spec.historySize.height)
            .background(lightBacking)
        try await renderPNG(
            view: historyView,
            size: Spec.historySize,
            appearance: .aqua,
            to: outputDirectory.appendingPathComponent(Spec.historyFilename)
        )

        // 2. Render Clip Queue screenshot (Light mode, 640x370 @2x).
        /// Clip Queue root view preloaded with the four showcase items.
        let clipQueueView = ClipQueueView(queue: appState.clipQueue)
            .environment(\.locale, Spec.locale)
            .defaultAppStorage(isolatedDefaults)
            .frame(width: Spec.clipQueueSize.width, height: Spec.clipQueueSize.height)
            .background(lightBacking)
        try await renderPNG(
            view: clipQueueView,
            size: Spec.clipQueueSize,
            appearance: .aqua,
            to: outputDirectory.appendingPathComponent(Spec.clipQueueFilename)
        )

        // 3. Render Quick Look screenshot (Dark mode, 900x520 @2x).
        /// Embedded Quick Look session without dimmed backdrop or speech pointer.
        let quickLookSession = QuickLookSession(item: quickLookItem)
        /// Embedded Quick Look card surface rendered directly for onboarding assets.
        let quickLookView = ClipboardQuickLookView(
            session: quickLookSession,
            showsBackdrop: false,
            onClose: {},
            onPaste: { _ in }
        )
        .environment(appState)
        .environment(\.locale, Spec.locale)
        .defaultAppStorage(isolatedDefaults)
        .frame(width: Spec.quickLookSize.width, height: Spec.quickLookSize.height)
        try await renderPNG(
            view: quickLookView,
            size: Spec.quickLookSize,
            appearance: .darkAqua,
            to: outputDirectory.appendingPathComponent(Spec.quickLookFilename)
        )
    }

    /// Hosts a SwiftUI view inside an offscreen `NSWindow` and writes a 2x Retina PNG snapshot.
    /// - Parameters:
    ///   - view: SwiftUI hierarchy to rasterize.
    ///   - size: Logical point size of the captured canvas.
    ///   - appearance: AppKit appearance name (`.aqua` or `.darkAqua`).
    ///   - outputURL: Target PNG file URL.
    private static func renderPNG<Content: View>(
        view: Content,
        size: CGSize,
        appearance: NSAppearance.Name,
        to outputURL: URL
    ) async throws {
        /// Hosting view bridging SwiftUI into AppKit's display cache.
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)

        /// Offscreen borderless window giving AppKit materials and text views a live window backing.
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = appearance == .darkAqua
            ? NSColor(white: 0.145, alpha: 1.0)
            : NSColor(srgbRed: 0.961, green: 0.953, blue: 0.941, alpha: 1.0)
        window.contentView = host
        window.setFrameOrigin(Spec.offscreenOrigin)
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        // Yield `@MainActor` so SwiftUI `.task` loaders (thumbnails, char counts) execute before capture.
        try await Task.sleep(for: Spec.layoutSettleDuration)
        // Blend visual-effect backdrops against the window's warm light fill instead of offscreen void.
        applyWithinWindowBlending(to: host)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        host.layoutSubtreeIfNeeded()

        /// Native Retina bitmap rep when running on a 2x display, or explicit 2x buffer fallback.
        let bitmap: NSBitmapImageRep
        if let nativeRep = host.bitmapImageRepForCachingDisplay(in: host.bounds),
           nativeRep.pixelsWide == Int(size.width) * Spec.pixelScale,
           nativeRep.pixelsHigh == Int(size.height) * Spec.pixelScale {
            bitmap = nativeRep
        } else if let explicitRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width) * Spec.pixelScale,
            pixelsHigh: Int(size.height) * Spec.pixelScale,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            explicitRep.size = size
            bitmap = explicitRep
        } else {
            throw RenderError.pngEncodingFailed(outputURL.lastPathComponent)
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)

        /// Encoded PNG bytes written atomically to disk.
        guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw RenderError.pngEncodingFailed(outputURL.lastPathComponent)
        }
        try pngData.write(to: outputURL, options: .atomic)
    }

    /// Switches `NSVisualEffectView` subviews to `.withinWindow` blending for deterministic offscreen capture.
    /// - Parameter view: Root AppKit view whose hierarchy is inspected.
    private static func applyWithinWindowBlending(to view: NSView) {
        if let effectView = view as? NSVisualEffectView {
            effectView.blendingMode = .withinWindow
            effectView.state = .active
        }
        for subview in view.subviews {
            applyWithinWindowBlending(to: subview)
        }
    }
}
#endif
