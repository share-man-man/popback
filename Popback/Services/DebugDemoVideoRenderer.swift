// Renders a deterministic offscreen MP4 and GIF product walkthrough with dynamic camera zoom/pan, direct card paste, keycap HUDs, and cursor ripple FX.
#if DEBUG
import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Headless frame-by-frame video and GIF renderer showcasing Popback's core workflows from `DebugDemoSeeder`.
@MainActor
enum DebugDemoVideoRenderer {

    // MARK: - Output Specifications

    /// Shared canvas, timing, layout, and encoding constants for the walkthrough video and GIF.
    enum Spec {
        /// Logical stage width in points (and output MP4 pixel width).
        nonisolated static let width: Int = 1280
        /// Logical stage height in points (and output MP4 pixel height).
        nonisolated static let height: Int = 800
        /// Maximum supersampling multiplier matching macro camera close-ups (`up to 2.0x` Retina).
        nonisolated static let maxCaptureScale: Double = 2.0
        /// Logical stage point size (`1280x800`).
        nonisolated static let stageSize = CGSize(width: 1280, height: 800)
        /// Downscaled GIF pixel width keeping README embeds crisp and lightweight.
        nonisolated static let gifWidth: Int = 880
        /// Downscaled GIF pixel height preserving the 16:10 aspect ratio.
        nonisolated static let gifHeight: Int = 550
        /// Output MP4 frame rate.
        nonisolated static let mp4FPS: Int = 24
        /// Output GIF frame rate (sampled evenly from rendered frames).
        nonisolated static let gifFPS: Int = 10
        /// Total walkthrough duration in seconds across all 6 scenes.
        nonisolated static let totalDuration: Double = 21.6
        /// Output H.264 MP4 filename.
        nonisolated static let mp4Filename = "popback-demo.mp4"
        /// Output animated GIF filename.
        nonisolated static let gifFilename = "popback-demo.gif"
        /// Visible height of the bottom Popback history panel inside the stage (`y = 496...800`).
        nonisolated static let panelHeight: CGFloat = 304
        /// Top Y of the simulated Markdown editor window (`height = 314`, bottom `y = 474` — just `22pt` above the panel).
        nonisolated static let editorTopPadding: CGFloat = 160
        /// Offscreen origin keeping capture windows outside all physical displays.
        nonisolated static let offscreenOrigin = CGPoint(x: -5600, y: -2800)
        /// Start time of the day-to-night cross-dissolve transition (seconds).
        nonisolated static let darkCrossfadeStart: Double = 15.35
        /// End time of the day-to-night cross-dissolve transition (seconds).
        nonisolated static let darkCrossfadeEnd: Double = 15.95
        /// Search query typed during Scene 2 to showcase multi-type full-text matches and keyword highlighting.
        nonisolated static let demoSearchQuery = "Popback"
        /// Maximum Quick Look popover bounds inside the `1280x800` video stage (wide enough for full toolbar labels).
        nonisolated static let maxDemoQuickLookSize = CGSize(width: 520, height: 386)
        /// Average H.264 bitrate (bits/s) balancing crisp UI text edges with compact file size.
        nonisolated static let mp4AverageBitRate: Int = 3_600_000
    }

    /// Measured UI target coordinates in untransformed `1280x800` top-left stage points.
    private enum StageTarget {
        /// Neutral resting spot between interactions.
        static let home = CGPoint(x: 785, y: 465)
        /// Resting spot near the first card after clicking the edge return tab.
        static let postScrollReset = CGPoint(x: 248, y: 565)
        /// Center of the flush left-edge semicircular "Scroll to Start" button (`<`).
        static let leftEdgeScrollTab = CGPoint(x: 11, y: 668)
        /// Center of Card #1 (`Release checklist`) in the history shelf (`x = 16...290, y = 548...784`).
        static let firstHistoryCard = CGPoint(x: 152, y: 652)
        /// Text input region inside `NavigationBarView`'s centered search field (`x = 358...608`).
        static let searchFieldInput = CGPoint(x: 425, y: 518)
        /// Inline clear (`xmark.circle.fill`) button inside the search field, just left of the filter icon.
        static let searchFieldClear = CGPoint(x: 571, y: 518)
        /// Centered `• Snippets` colored pinboard tab in `NavigationBarView`.
        static let snippetsPinboardTab = CGPoint(x: 764, y: 518)
    }

    /// Errors thrown during headless video or GIF encoding.
    enum VideoRenderError: LocalizedError {
        /// Required seeded fixture could not be located.
        case missingFixture(String)
        /// AppKit display rasterization failed for a frame.
        case frameCaptureFailed(Int)
        /// `AVAssetWriter` failed to initialize or finalize the MP4 container.
        case mp4EncodingFailed(String)
        /// `CGImageDestination` failed to finalize the animated GIF file.
        case gifEncodingFailed

        var errorDescription: String? {
            switch self {
            case .missingFixture(let name):
                return "Missing demo fixture for video rendering: \(name)"
            case .frameCaptureFailed(let frame):
                return "Failed to rasterize offscreen frame #\(frame)"
            case .mp4EncodingFailed(let detail):
                return "MP4 encoding failed: \(detail)"
            case .gifEncodingFailed:
                return "Animated GIF encoding failed"
            }
        }
    }

    // MARK: - Math & Easing Curves

    /// Clamps and normalizes `time` within `[start, end]` into `0...1`.
    nonisolated static func normalizedProgress(at time: Double, from start: Double, to end: Double) -> Double {
        DebugDemoSeeder.VideoTimelineMath.normalizedProgress(at: time, from: start, to: end)
    }

    /// Cubic ease-out curve (`1 - (1 - t)^3`) for crisp decelerations.
    nonisolated static func easeOutCubic(_ t: Double) -> Double {
        DebugDemoSeeder.VideoTimelineMath.easeOutCubic(t)
    }

    /// Quartic ease-in-out curve for smooth camera zoom/pan and scroll motion.
    nonisolated static func easeInOutQuart(_ t: Double) -> Double {
        DebugDemoSeeder.VideoTimelineMath.easeInOutQuart(t)
    }

    /// Critically-damped spring approximation with subtle overshoot for panel slide-in and popovers.
    nonisolated static func springPop(_ t: Double) -> Double {
        DebugDemoSeeder.VideoTimelineMath.springPop(t)
    }

    /// Linearly interpolates between two `CGFloat` values.
    nonisolated static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: Double) -> CGFloat {
        a + (b - a) * CGFloat(t)
    }

    /// Linearly interpolates between two `CGPoint` coordinates.
    nonisolated static func lerpPoint(_ a: CGPoint, _ b: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t))
    }

    // MARK: - Scene Captions & Overlay Descriptors

    /// Top chapter pill descriptor localized in English and Simplified Chinese.
    fileprivate struct ChapterCaption: Equatable {
        /// Step number `1...6`.
        let step: Int
        /// Total steps (`6`).
        let totalSteps: Int
        /// SF Symbol icon paired with the chapter text.
        let symbolName: String
        /// Localized chapter description.
        let title: String
    }

    /// 3D keycap shortcut toast descriptor.
    fileprivate struct KeycapHUD: Equatable {
        /// Ordered keycap labels such as `["⇧", "⌘", "V"]`.
        let keys: [String]
        /// Short action label beside the keys.
        let label: String
        /// Visibility progress (`0...1`).
        let opacity: Double
        /// Key-press pop scale factor.
        let scale: CGFloat
    }

    /// Content block pasted into the focused editor input box (either from History Card selection or Clip Queue).
    fileprivate struct EditorPastedBlock: Identifiable, Equatable {
        /// Unique block identifier.
        let id: Int
        /// Tag badge shown next to the inserted content (`History` or `Queue 1/2`).
        let badge: String
        /// Inserted text content (supports single-line or compact multi-line).
        let text: String
        /// Whether to render `text` in a monospaced font.
        let isMonospaced: Bool
        /// Slide-in progress (`0...1`).
        let revealProgress: Double
        /// Warm highlight flash opacity (`0...1`) that fades out after insertion.
        let highlightOpacity: Double
    }

    /// Camera framing state applied in CoreGraphics after capturing the adaptively supersampled stage.
    fileprivate struct CameraFrame: Equatable {
        /// Zoom factor (`1.0` = full `1280x800` desktop, up to `~1.86` for macro search close-ups).
        var scale: CGFloat = 1.0
        /// Stage focal point (top-left coordinates) centered into the viewport.
        var focusPoint: CGPoint = CGPoint(x: 640, y: 400)
    }

    // MARK: - Observable Stage State

    /// Per-frame mutable stage model driving SwiftUI desktop & HUD views deterministically at timestamp `t`.
    @MainActor
    @Observable
    fileprivate final class StageDirectorModel {
        /// Whether the stage renders in dark appearance.
        var isDarkAppearance: Bool = false
        /// Intro/Outro brand curtain opacity (`1` at `0s`, fades out to `0`, fades back to `1` at end).
        var brandCurtainOpacity: Double = 1.0
        /// Subtle scale applied to the brand curtain emblem.
        var brandCurtainScale: CGFloat = 1.0

        /// CoreGraphics camera zoom and focal point (kept outside SwiftUI layout so `onGeometryChange` & `LazyHGrid` stay `1:1`).
        var camera = CameraFrame()

        /// Vertical slide offset of the bottom history panel (`0` = fully open, `panelHeight + 40` = offscreen).
        var panelYOffset: CGFloat = Spec.panelHeight + 40
        /// Opacity of the bottom history panel.
        var panelOpacity: Double = 0

        /// Whether the editor's input box currently displays an emphasized focus ring (during direct paste & Clip Queue).
        var editorInputFocusGlow: Double = 0
        /// Blocks dynamically pasted into the editor's focused input box.
        var pastedEditorBlocks: [EditorPastedBlock] = []

        /// Spotlight scrim and Quick Look popover visibility (`0...1`).
        var quickLookProgress: Double = 0
        /// Horizontal center X of the anchored Quick Look bubble in stage coordinates.
        var quickLookCenterX: CGFloat = 436
        /// Preferred Quick Look bubble size for the active previewed item.
        var quickLookSize: CGSize = DesignTokens.QuickLook.colorPreferredSize

        /// Visibility and pop progress of the top-right floating Clip Queue window (`0...1`).
        var clipQueueProgress: Double = 0
        /// Number of queue items consumed so far (`0`, `1`, or `2`).
        var consumedQueueCount: Int = 0
        /// Subtle pulse glow around Popback's menu bar icon when active (`0...1`).
        var menuBarPulse: Double = 0

        /// Virtual pointer location in stage coordinates.
        var cursorPosition: CGPoint = StageTarget.home
        /// Virtual pointer opacity (`0...1`).
        var cursorOpacity: Double = 0
        /// Virtual pointer press scale (`< 1.0` during click, `1.0` resting).
        var cursorScale: CGFloat = 1.0
        /// Click ripple progress (`nil` when inactive, `0...1` while expanding).
        var clickRippleProgress: Double? = nil
        /// Stage position where the active click ripple originated.
        var clickRippleOrigin: CGPoint = .zero

        /// Active 3D keycap shortcut HUD, if any.
        var keycapHUD: KeycapHUD? = nil
        /// Active top chapter caption pill, if enabled.
        var caption: ChapterCaption? = nil
        /// Opacity of the top chapter caption pill (`0...1`).
        var captionOpacity: Double = 0

        /// Whether any screen-space HUD overlay needs to be composited on this frame.
        var hasVisibleHUD: Bool {
            brandCurtainOpacity > 0.004 ||
            captionOpacity > 0.004 ||
            (keycapHUD?.opacity ?? 0) > 0.004
        }
    }

    // MARK: - Public Entry Point

    /// Renders `popback-demo.mp4` and `popback-demo.gif` into `options.outputDirectory`.
    /// - Parameter options: Output directory, locale, and caption configuration.
    static func renderAll(options: DebugDemoSeeder.DemoVideoOptions) async throws {
        // Prevent macOS App Nap from coalescing timers while running headlessly with `.prohibited` activation policy.
        /// System activity assertion keeping main-thread tasks unthrottled throughout encoding.
        let activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical],
            reason: "Headless demo video rendering"
        )
        defer { ProcessInfo.processInfo.endActivity(activityToken) }

        try FileManager.default.createDirectory(at: options.outputDirectory, withIntermediateDirectories: true)

        /// Isolated preferences domain keeping local developer settings untouched.
        let suiteName = "io.github.share-man-man.popback.videodemo.\(UUID().uuidString)"
        /// Ephemeral `UserDefaults` store injected into the hosted SwiftUI hierarchy.
        let isolatedDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { isolatedDefaults.removePersistentDomain(forName: suiteName) }

        /// Temporary directory backing an isolated real SQLite store so SwiftData `#Predicate` pushdown runs identically to production.
        let tempStoreDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PopbackDemoVideoStore.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempStoreDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempStoreDir) }

        /// Full SwiftData schema hosted in the isolated temporary SQLite file.
        let schema = Schema([
            ClipboardItem.self,
            Pinboard.self,
            PinboardEntry.self,
            ExcludedApp.self,
        ])
        /// Store file URL inside `tempStoreDir`.
        let tempStoreURL = tempStoreDir.appendingPathComponent("DemoVideo.store")
        /// Isolated SQLite-backed container preventing any contact with the user's real clipboard database.
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(url: tempStoreURL, cloudKitDatabase: .none)]
        )

        /// Fixed reference timestamp so relative card ages stay deterministic across runs.
        let referenceNow = Date()
        try DebugDemoSeeder.seed(into: container.mainContext, now: referenceNow)
        ThumbnailImageCache.clear()
        ClipMetadata.clear()

        /// Seeded demo clips indexed by their deterministic UUIDs.
        let allItems = try container.mainContext.fetch(FetchDescriptor<ClipboardItem>())
        /// Lookup dictionary mapping demo UUIDs to live `ClipboardItem` models.
        let itemsByID = Dictionary(uniqueKeysWithValues: allItems.map { ($0.id, $0) })

        for item in allItems where item.contentType == .image {
            _ = ThumbnailImageCache.image(for: item)
        }

        guard itemsByID[DebugDemoSeeder.DemoID.releaseChecklist] != nil,
              let tealColorItem = itemsByID[DebugDemoSeeder.DemoID.tealColor],
              let brandImageItem = itemsByID[DebugDemoSeeder.DemoID.brandCardImage],
              let designURLItem = itemsByID[DebugDemoSeeder.DemoID.designDocsURL],
              let swiftSnippetItem = itemsByID[DebugDemoSeeder.DemoID.swiftSnippet] else {
            throw VideoRenderError.missingFixture("Core demo clips")
        }

        /// Ordered clips loaded into the Clip Queue during Scene 6.
        let queueShowcaseItems = [designURLItem, tealColorItem, swiftSnippetItem]

        /// Precomputed Quick Look bubble size for the color swatch card.
        let colorQuickLookSize = ClipPreviewerRegistry.shared
            .previewer(for: tealColorItem)
            .preferredSize(
                for: tealColorItem,
                session: QuickLookSession(item: tealColorItem),
                maxSize: Spec.maxDemoQuickLookSize
            )
        /// Precomputed Quick Look bubble size for the brand PNG card (using a decoded image session so toolbar width fits `[Paste]`).
        let imageQuickLookSize = ClipPreviewerRegistry.shared
            .previewer(for: brandImageItem)
            .preferredSize(
                for: brandImageItem,
                session: QuickLookSession(item: brandImageItem),
                maxSize: Spec.maxDemoQuickLookSize
            )

        /// Isolated `AppState` driving `HistoryPanelView`, `QuickLookSession`, and `ClipQueueView` synchronously on `mainContext`.
        let appState = AppState(cardColors: CardColors(defaults: isolatedDefaults))
        appState.directPastePermission.assumePermissionGrantedForPreview()
        appState.selectedTab = .history
        appState.searchState.selectedIndex = 0
        appState.clipQueue.loadPreviewItems(queueShowcaseItems)

        /// Live Quick Look session switched between `tealColorItem` and `brandImageItem` in Scene 4.
        let quickLookSession = QuickLookSession(item: tealColorItem)
        /// Frame-by-frame stage director model.
        let director = StageDirectorModel()
        /// Whether Simplified Chinese labels and captions were requested.
        let isChinese = options.localeIdentifier.lowercased().hasPrefix("zh")
        /// SwiftUI locale applied to both offscreen hosting views.
        let stageLocale = Locale(identifier: isChinese ? "zh-Hans" : "en")

        /// Untransformed `1280x800` desktop stage hosting `HistoryPanelView`, `QuickLook`, `ClipQueue`, and cursor FX.
        let desktopStageView = DemoDesktopStageView(
            director: director,
            quickLookSession: quickLookSession,
            isChinese: isChinese
        )
        .environment(appState)
        .modelContainer(container)
        .environment(\.locale, stageLocale)
        .defaultAppStorage(isolatedDefaults)
        .frame(width: Spec.stageSize.width, height: Spec.stageSize.height)

        /// Screen-space `1280x800` overlay hosting chapter pills, 3D keycap HUDs, and intro/outro curtains unaffected by camera zoom.
        let hudOverlayView = DemoHUDOverlayView(
            director: director,
            isChinese: isChinese
        )
        .environment(\.locale, stageLocale)
        .frame(width: Spec.stageSize.width, height: Spec.stageSize.height)

        /// Primary hosting view rendering the untransformed desktop stage.
        let stageHost = NSHostingView(rootView: desktopStageView)
        stageHost.frame = NSRect(origin: .zero, size: Spec.stageSize)

        /// Secondary transparent hosting view rendering screen-space HUD overlays.
        let hudHost = NSHostingView(rootView: hudOverlayView)
        hudHost.frame = NSRect(origin: .zero, size: Spec.stageSize)

        /// Offscreen buffered window providing live backing for `NSVisualEffectView` materials in the desktop stage.
        let stageWindow = NSWindow(
            contentRect: NSRect(origin: .zero, size: Spec.stageSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        stageWindow.appearance = NSAppearance(named: .aqua)
        stageWindow.backgroundColor = NSColor(srgbRed: 0.961, green: 0.949, blue: 0.933, alpha: 1.0)
        stageWindow.contentView = stageHost
        stageWindow.setFrameOrigin(Spec.offscreenOrigin)
        stageWindow.orderBack(nil)
        defer { stageWindow.orderOut(nil) }

        /// Offscreen transparent window backing the screen-space HUD layer.
        let hudWindow = NSWindow(
            contentRect: NSRect(origin: .zero, size: Spec.stageSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        hudWindow.isOpaque = false
        hudWindow.backgroundColor = .clear
        hudWindow.appearance = NSAppearance(named: .aqua)
        hudWindow.contentView = hudHost
        hudWindow.setFrameOrigin(CGPoint(x: Spec.offscreenOrigin.x, y: Spec.offscreenOrigin.y - 1200))
        hudWindow.orderBack(nil)
        defer { hudWindow.orderOut(nil) }

        // Pre-warm SwiftUI `.task` modifiers across History and both Pinboard tabs so thumbnails and code blocks
        // are already resident on the very first frame each tab appears.
        for warmTab in [
            PanelTab.pinboard(DebugDemoSeeder.DemoID.snippetsBoard),
            PanelTab.pinboard(DebugDemoSeeder.DemoID.designBoard),
            PanelTab.history,
        ] {
            appState.selectedTab = warmTab
            await settleViews(stageHost: stageHost, hudHost: hudHost, scrollX: 0, milliseconds: 80)
        }
        try await Task.sleep(for: .milliseconds(220))
        await settleViews(stageHost: stageHost, hudHost: hudHost, scrollX: 0, milliseconds: 40)

        /// Destination MP4 file URL.
        let mp4URL = options.outputDirectory.appendingPathComponent(Spec.mp4Filename)
        /// Destination GIF file URL.
        let gifURL = options.outputDirectory.appendingPathComponent(Spec.gifFilename)
        if FileManager.default.fileExists(atPath: mp4URL.path) {
            try FileManager.default.removeItem(at: mp4URL)
        }
        if FileManager.default.fileExists(atPath: gifURL.path) {
            try FileManager.default.removeItem(at: gifURL)
        }

        /// Streaming H.264 MP4 asset writer.
        let mp4Encoder = try MP4StreamEncoder(
            outputURL: mp4URL,
            width: Spec.width,
            height: Spec.height,
            fps: Int32(Spec.mp4FPS)
        )

        /// Total number of MP4 frames across `totalDuration`.
        let totalFrames = Int((Spec.totalDuration * Double(Spec.mp4FPS)).rounded())
        /// Downsampled `CGImage` frames collected for the 10fps animated GIF.
        var gifFrames: [CGImage] = []
        gifFrames.reserveCapacity(Int(Spec.totalDuration * Double(Spec.gifFPS)) + 4)
        /// Next timestamp (in seconds) at which a frame should be sampled for the 10fps GIF.
        var nextGIFSampleTime: Double = 0
        /// Interval between consecutive GIF frames (`0.1s`).
        let gifFrameInterval = 1.0 / Double(Spec.gifFPS)

        /// Immutable context passed to the timeline evaluator on each frame.
        let fixtures = TimelineFixtures(
            tealColorItem: tealColorItem,
            brandImageItem: brandImageItem,
            colorQuickLookSize: colorQuickLookSize,
            imageQuickLookSize: imageQuickLookSize,
            queueShowcaseItems: queueShowcaseItems,
            isChinese: isChinese,
            showsCaptions: options.showsCaptions
        )

        for frameIndex in 0..<totalFrames {
            /// Exact timestamp (seconds) of this frame on the 24fps timeline.
            let time = Double(frameIndex) / Double(Spec.mp4FPS)

            /// Final `1280x800` composited `CGImage` for `time`.
            let frameImage: CGImage
            if time >= Spec.darkCrossfadeStart && time <= Spec.darkCrossfadeEnd {
                /// Blend factor `0...1` from Light Mode to Dark Mode.
                let blend = easeInOutQuart(
                    normalizedProgress(at: time, from: Spec.darkCrossfadeStart, to: Spec.darkCrossfadeEnd)
                )
                let settleLight = applyTimeline(
                    at: time,
                    forceDark: false,
                    director: director,
                    appState: appState,
                    quickLookSession: quickLookSession,
                    fixtures: fixtures
                )
                /// Light-mode frame rendered at the same timestamp.
                let lightImage = try await captureCompositedFrame(
                    stageHost: stageHost,
                    stageWindow: stageWindow,
                    hudHost: hudHost,
                    hudWindow: hudWindow,
                    director: director,
                    isDark: false,
                    scrollX: desiredHistoryScrollOffset(at: time),
                    needsAsyncSettle: settleLight,
                    frameIndex: frameIndex
                )

                let settleDark = applyTimeline(
                    at: time,
                    forceDark: true,
                    director: director,
                    appState: appState,
                    quickLookSession: quickLookSession,
                    fixtures: fixtures
                )
                /// Dark-mode frame rendered at the same timestamp.
                let darkImage = try await captureCompositedFrame(
                    stageHost: stageHost,
                    stageWindow: stageWindow,
                    hudHost: hudHost,
                    hudWindow: hudWindow,
                    director: director,
                    isDark: true,
                    scrollX: desiredHistoryScrollOffset(at: time),
                    needsAsyncSettle: settleDark,
                    frameIndex: frameIndex
                )

                frameImage = try blendImages(bottom: lightImage, top: darkImage, alpha: blend, frameIndex: frameIndex)
            } else {
                /// Natural appearance state outside the cross-dissolve window.
                let isDark = time > Spec.darkCrossfadeEnd
                let needsAsyncSettle = applyTimeline(
                    at: time,
                    forceDark: isDark,
                    director: director,
                    appState: appState,
                    quickLookSession: quickLookSession,
                    fixtures: fixtures
                )
                frameImage = try await captureCompositedFrame(
                    stageHost: stageHost,
                    stageWindow: stageWindow,
                    hudHost: hudHost,
                    hudWindow: hudWindow,
                    director: director,
                    isDark: isDark,
                    scrollX: desiredHistoryScrollOffset(at: time),
                    needsAsyncSettle: needsAsyncSettle,
                    frameIndex: frameIndex
                )
            }

            try mp4Encoder.append(image: frameImage, frameIndex: frameIndex)

            if time + 1e-6 >= nextGIFSampleTime {
                if let scaled = downscaleImage(frameImage, width: Spec.gifWidth, height: Spec.gifHeight) {
                    gifFrames.append(scaled)
                }
                nextGIFSampleTime += gifFrameInterval
            }

            if frameIndex.isMultiple(of: 16) {
                await Task.yield()
            }
        }

        try await mp4Encoder.finish()
        try encodeAnimatedGIF(frames: gifFrames, frameDelay: gifFrameInterval, to: gifURL)
    }

    // MARK: - 6-Scene Timeline Choreography (`0.0s -> 21.6s`)

    /// Immutable references used while evaluating each frame's state.
    private struct TimelineFixtures {
        /// Teal color clip previewed first in Scene 4 Quick Look.
        let tealColorItem: ClipboardItem
        /// Brand PNG image clip previewed second in Scene 4 Quick Look.
        let brandImageItem: ClipboardItem
        /// Preferred Quick Look dimensions for `tealColorItem`.
        let colorQuickLookSize: CGSize
        /// Preferred Quick Look dimensions for `brandImageItem`.
        let imageQuickLookSize: CGSize
        /// Clips sequentially dequeued in Scene 6 Clip Queue.
        let queueShowcaseItems: [ClipboardItem]
        /// Whether UI strings and captions render in Simplified Chinese.
        let isChinese: Bool
        /// Whether top chapter pills are rendered.
        let showsCaptions: Bool
    }

    /// Computes the horizontal scroll offset (`x` in points) applied to the history shelf at timestamp `t`.
    /// - Parameter t: Current timestamp in seconds.
    /// - Returns: Desired horizontal scroll offset in points.
    private static func desiredHistoryScrollOffset(at t: Double) -> CGFloat {
        if t < 2.00 { return 0 }
        if t < 3.10 {
            /// Smooth rightward scroll revealing cards #5–#8 and triggering the flush left-edge semicircle button.
            let p = easeInOutQuart(normalizedProgress(at: t, from: 2.00, to: 3.10))
            return lerp(0, 380, p)
        }
        if t < 3.88 { return 380 }
        if t < 4.52 {
            /// Smooth return to `x = 0` after clicking the left-edge semicircle button.
            let p = easeOutCubic(normalizedProgress(at: t, from: 3.88, to: 4.52))
            return lerp(380, 0, p)
        }
        return 0
    }

    /// Evaluates every stage property, camera zoom/pan, AppState selection, search string, direct paste, Quick Look, and FX for `t`.
    @discardableResult
    private static func applyTimeline(
        at t: Double,
        forceDark: Bool,
        director: StageDirectorModel,
        appState: AppState,
        quickLookSession: QuickLookSession,
        fixtures: TimelineFixtures
    ) -> Bool {
        /// Tracks whether an async SwiftUI `.onChange` or `.task` data transition fired on this exact frame.
        var needsAsyncSettle = false
        director.isDarkAppearance = forceDark

        // 1. Intro (`0.0–1.05s`) & Seamless Loop Outro (`20.90–21.60s`) Brand Curtain
        if t < 1.05 {
            let fadeOut = easeInOutQuart(normalizedProgress(at: t, from: 0.65, to: 1.05))
            let popIn = easeOutCubic(normalizedProgress(at: t, from: 0.0, to: 0.42))
            director.brandCurtainOpacity = 1.0 - fadeOut
            director.brandCurtainScale = lerp(0.94, 1.0, popIn) + CGFloat(fadeOut) * 0.05
        } else if t > 20.90 {
            let fadeIn = easeInOutQuart(normalizedProgress(at: t, from: 20.90, to: 21.50))
            director.brandCurtainOpacity = fadeIn
            director.brandCurtainScale = lerp(1.04, 1.0, fadeIn)
        } else {
            director.brandCurtainOpacity = 0
            director.brandCurtainScale = 1.0
        }

        // 2. Bottom History Panel Lifecycle:
        //    - Opens at `1.18s`
        //    - Auto-dismisses at `9.62s` upon Direct Card Paste (Scene 3), then re-summons at `11.65s` for Quick Look!
        //    - Final slide-out at `18.05s` for the Clip Queue finale.
        if t < 1.18 {
            director.panelYOffset = Spec.panelHeight + 36
            director.panelOpacity = 0
        } else if t < 1.72 {
            let p = springPop(normalizedProgress(at: t, from: 1.18, to: 1.72))
            director.panelYOffset = (1 - CGFloat(p)) * (Spec.panelHeight + 24)
            director.panelOpacity = min(1, normalizedProgress(at: t, from: 1.18, to: 1.40))
        } else if t < 9.62 {
            director.panelYOffset = 0
            director.panelOpacity = 1
        } else if t < 10.02 {
            // Auto-hide panel right as the user pastes Card #1 into the active input field above.
            let p = easeInOutQuart(normalizedProgress(at: t, from: 9.62, to: 10.02))
            director.panelYOffset = CGFloat(p) * (Spec.panelHeight + 36)
            director.panelOpacity = 1 - p
        } else if t < 11.65 {
            director.panelYOffset = Spec.panelHeight + 36
            director.panelOpacity = 0
        } else if t < 12.15 {
            // Re-open panel smoothly for Scene 4 Quick Look.
            let p = springPop(normalizedProgress(at: t, from: 11.65, to: 12.15))
            director.panelYOffset = (1 - CGFloat(p)) * (Spec.panelHeight + 24)
            director.panelOpacity = min(1, normalizedProgress(at: t, from: 11.65, to: 11.85))
        } else if t < 18.05 {
            director.panelYOffset = 0
            director.panelOpacity = 1
        } else if t < 18.52 {
            let p = easeInOutQuart(normalizedProgress(at: t, from: 18.05, to: 18.52))
            director.panelYOffset = CGFloat(p) * (Spec.panelHeight + 36)
            director.panelOpacity = 1 - p
        } else {
            director.panelYOffset = Spec.panelHeight + 36
            director.panelOpacity = 0
        }

        // 3. Bold, Dynamic Camera Zoom & Follow-Pan Choreography across all 6 Scenes
        director.camera = evaluateCamera(at: t)

        // 4. Tab Selection (History vs Colored Pinboards in Scene 5)
        let desiredTab: PanelTab
        if t >= 16.28 && t < 17.12 {
            desiredTab = .pinboard(DebugDemoSeeder.DemoID.snippetsBoard)
        } else if t >= 17.12 && t < 18.20 {
            desiredTab = .pinboard(DebugDemoSeeder.DemoID.designBoard)
        } else {
            desiredTab = .history
        }
        if appState.selectedTab != desiredTab {
            appState.selectedTab = desiredTab
            needsAsyncSettle = true
        }

        // 5. Scene 2: Macro Close-Up Async Search Typing, Debounce Spinner & Multi-Type Keyword Highlighting (`5.45s – 8.10s`)
        let fullQuery = Spec.demoSearchQuery
        if t >= 5.48 && t < 8.05 {
            let typedProgress = normalizedProgress(at: t, from: 5.48, to: 6.22)
            let charCount = max(1, min(fullQuery.count, Int((Double(fullQuery.count) * typedProgress).rounded(.up))))
            let draft = String(fullQuery.prefix(charCount))
            if appState.searchState.searchText != draft {
                appState.searchState.searchText = draft
            }

            if t < 6.42 {
                // Typing & debounce phase: search field shows spinning indicator + terracotta active ring.
                appState.searchState.beginQueryExecution()
                if !appState.searchState.debouncedSearchText.isEmpty {
                    appState.searchState.debouncedSearchText = ""
                    needsAsyncSettle = true
                }
            } else {
                // Debounce settles: 3 multi-type cards appear with glowing `"Popback"` keyword highlights.
                if appState.searchState.debouncedSearchText != fullQuery {
                    appState.searchState.debouncedSearchText = fullQuery
                    needsAsyncSettle = true
                }
                appState.searchState.finishQueryExecution()
            }
        } else {
            appState.searchState.finishQueryExecution()
            if !appState.searchState.searchText.isEmpty {
                appState.searchState.searchText = ""
            }
            if !appState.searchState.debouncedSearchText.isEmpty {
                appState.searchState.debouncedSearchText = ""
                needsAsyncSettle = true
            }
        }

        // 6. Selected Card Index & Scene 4 Anchored Quick Look (`12.20s – 15.15s`)
        if t >= 12.15 && t < 13.68 {
            appState.searchState.selectedIndex = 1
        } else if t >= 13.68 && t < 15.25 {
            appState.searchState.selectedIndex = 2
        } else {
            appState.searchState.selectedIndex = 0
        }

        if t >= 12.30 && t < 15.12 {
            let enter = springPop(normalizedProgress(at: t, from: 12.30, to: 12.66))
            let exit = easeInOutQuart(normalizedProgress(at: t, from: 14.80, to: 15.12))
            if director.quickLookProgress <= 0.005 {
                needsAsyncSettle = true
            }
            director.quickLookProgress = max(0, enter * (1 - exit))

            // Smoothly glide Quick Look from Card #2 (Teal Color) to Card #3 (Brand Image) using each previewer's real preferredSize.
            let switchBlend = easeInOutQuart(normalizedProgress(at: t, from: 13.68, to: 14.05))
            if t < 13.78 {
                if quickLookSession.item.id != fixtures.tealColorItem.id {
                    quickLookSession.update(item: fixtures.tealColorItem, screenFrame: .zero, visiblePanelFrame: .zero)
                    needsAsyncSettle = true
                }
            } else {
                if quickLookSession.item.id != fixtures.brandImageItem.id {
                    quickLookSession.update(item: fixtures.brandImageItem, screenFrame: .zero, visiblePanelFrame: .zero)
                    needsAsyncSettle = true
                }
            }
            director.quickLookCenterX = lerp(436, 712, switchBlend)
            director.quickLookSize = CGSize(
                width: lerp(fixtures.colorQuickLookSize.width, fixtures.imageQuickLookSize.width, switchBlend),
                height: lerp(fixtures.colorQuickLookSize.height, fixtures.imageQuickLookSize.height, switchBlend)
            )
        } else {
            director.quickLookProgress = 0
        }

        // 7. Editor Input Focus & Pasted Blocks (Scene 3 Direct History Card Paste + Scene 6 Sequential Clip Queue)
        var blocks: [EditorPastedBlock] = []

        // Scene 3 (`9.94s+`): Direct paste from selecting Card #1 (`Release checklist`) in History!
        if t >= 9.94 {
            let reveal = springPop(normalizedProgress(at: t, from: 9.94, to: 10.30))
            let flash = 1.0 - easeOutCubic(normalizedProgress(at: t, from: 10.00, to: 10.95))
            blocks.append(EditorPastedBlock(
                id: 1,
                badge: fixtures.isChinese ? "历史直贴" : "Direct Paste",
                text: "✓ Verify universal build   ✓ Write release notes   ✓ Archive artwork",
                isMonospaced: false,
                revealProgress: reveal,
                highlightOpacity: flash
            ))
        }

        // Scene 6 (`18.35s – 20.95s`): Sequential Clip Queue floating window & ordered `⌘V` pastes
        if t >= 18.35 && t < 20.98 {
            let enter = springPop(normalizedProgress(at: t, from: 18.35, to: 18.72))
            let exit = easeInOutQuart(normalizedProgress(at: t, from: 20.68, to: 20.98))
            if director.clipQueueProgress <= 0.005 {
                needsAsyncSettle = true
            }
            director.clipQueueProgress = max(0, enter * (1 - exit))
            director.menuBarPulse = sin(normalizedProgress(at: t, from: 18.35, to: 20.55) * .pi)

            let targetConsumed: Int
            if t >= 19.82 {
                targetConsumed = 2
            } else if t >= 18.96 {
                targetConsumed = 1
            } else {
                targetConsumed = 0
            }

            if director.consumedQueueCount != targetConsumed {
                appState.clipQueue.loadPreviewItems(fixtures.queueShowcaseItems)
                for _ in 0..<targetConsumed {
                    appState.clipQueue.consumePreviewNext()
                }
                director.consumedQueueCount = targetConsumed
                needsAsyncSettle = true
            }

            if t >= 18.96 {
                let reveal = springPop(normalizedProgress(at: t, from: 18.96, to: 19.30))
                let flash = 1.0 - easeOutCubic(normalizedProgress(at: t, from: 19.00, to: 19.70))
                blocks.append(EditorPastedBlock(
                    id: 2,
                    badge: "Queue 1/3",
                    text: "https://developer.apple.com/design/",
                    isMonospaced: true,
                    revealProgress: reveal,
                    highlightOpacity: flash
                ))
            }
            if t >= 19.82 {
                let reveal = springPop(normalizedProgress(at: t, from: 19.82, to: 20.16))
                let flash = 1.0 - easeOutCubic(normalizedProgress(at: t, from: 19.86, to: 20.56))
                blocks.append(EditorPastedBlock(
                    id: 3,
                    badge: "Queue 2/3",
                    text: "Accent Token · #168485  rgb(22, 132, 133)",
                    isMonospaced: true,
                    revealProgress: reveal,
                    highlightOpacity: flash
                ))
            }
        } else {
            director.clipQueueProgress = 0
            director.menuBarPulse = 0
            if director.consumedQueueCount != 0 {
                appState.clipQueue.loadPreviewItems(fixtures.queueShowcaseItems)
                director.consumedQueueCount = 0
            }
        }

        director.pastedEditorBlocks = blocks

        // Highlight the editor's active input box border whenever a paste is landing (Scene 3 & Scene 6).
        if t >= 9.55 && t < 11.65 {
            let enter = easeOutCubic(normalizedProgress(at: t, from: 9.55, to: 9.90))
            let exit = easeInOutQuart(normalizedProgress(at: t, from: 11.25, to: 11.65))
            director.editorInputFocusGlow = enter * (1 - exit)
        } else if t >= 18.40 && t < 20.80 {
            let enter = easeOutCubic(normalizedProgress(at: t, from: 18.40, to: 18.80))
            let exit = easeInOutQuart(normalizedProgress(at: t, from: 20.45, to: 20.80))
            director.editorInputFocusGlow = enter * (1 - exit)
        } else {
            director.editorInputFocusGlow = 0
        }

        // 8. Virtual Pointer Trajectory & Click Ripple FX
        updateCursorAndRipples(at: t, director: director)

        // 9. 3D Keycap Shortcut HUDs
        director.keycapHUD = activeKeycapHUD(at: t, isChinese: fixtures.isChinese)

        // 10. Top Chapter Caption Pill
        if fixtures.showsCaptions, let (chapter, opacity) = activeChapterCaption(at: t, isChinese: fixtures.isChinese) {
            director.caption = chapter
            director.captionOpacity = opacity
        } else {
            director.caption = nil
            director.captionOpacity = 0
        }
        return needsAsyncSettle
    }

    /// Computes bold, Screen-Studio-style camera zoom (`up to 1.86x`) and smooth focal whip-pans across all 6 scenes.
    private static func evaluateCamera(at t: Double) -> CameraFrame {
        /// Default wide desktop framing (`1.0x`).
        let wideFocus = CGPoint(x: 640, y: 400)
        /// Scene 1 close-up target on the flush left-edge `<` button & leading cards (`1.54x`).
        let edgeScrollFocus = CGPoint(x: 215, y: 655)
        /// Scene 2A macro close-up target directly on the centered Search Bar (`1.86x`).
        let searchMacroFocus = CGPoint(x: 488, y: 530)
        /// Scene 2B medium-close framing showing Search Bar + all 3 highlighted multi-type cards (`1.46x`).
        let searchResultsFocus = CGPoint(x: 640, y: 625)
        /// Scene 3A close-up on Card #1 (`Release checklist`) & nearby editor bottom (`1.56x`).
        let selectCardFocus = CGPoint(x: 235, y: 635)
        /// Scene 3B whip-pan close-up onto the focused Editor Input Box receiving the direct paste (`1.68x`).
        let pastedInputFocus = CGPoint(x: 640, y: 345)
        /// Scene 4A Quick Look framing above Card #2 (`Color`, `1.30x`).
        let quickLookColorFocus = CGPoint(x: 445, y: 385)
        /// Scene 4B Quick Look framing panned right above Card #3 (`Brand Preview`, `1.30x`).
        let quickLookImageFocus = CGPoint(x: 700, y: 385)
        /// Scene 5 close-up on Colored Pinboard tabs & Dark Mode shelf cards (`1.54x`).
        let pinboardFocus = CGPoint(x: 690, y: 618)
        /// Scene 6 side-by-side close-up framing the Editor Input Box + floating Clip Queue (`1.36x`).
        let clipQueueFocus = CGPoint(x: 650, y: 292)

        if t < 3.00 {
            // Wide establishing shot for Intro & initial horizontal card scroll.
            return CameraFrame(scale: 1.0, focusPoint: wideFocus)
        } else if t < 3.58 {
            // Push in to `1.54x` on the flush left-edge `<` scroll-to-start button.
            let p = easeInOutQuart(normalizedProgress(at: t, from: 3.00, to: 3.58))
            return CameraFrame(
                scale: lerp(1.0, 1.54, p),
                focusPoint: lerpPoint(wideFocus, edgeScrollFocus, p)
            )
        } else if t < 4.72 {
            return CameraFrame(scale: 1.54, focusPoint: edgeScrollFocus)
        } else if t < 5.38 {
            // Dramatic push & pan from left edge (`1.54x`) into a `1.86x` macro close-up on the Search Input!
            let p = easeInOutQuart(normalizedProgress(at: t, from: 4.72, to: 5.38))
            return CameraFrame(
                scale: lerp(1.54, 1.86, p),
                focusPoint: lerpPoint(edgeScrollFocus, searchMacroFocus, p)
            )
        } else if t < 6.40 {
            // Hold `1.86x` macro close-up while typing `"Popback"` with live debounce spinner.
            return CameraFrame(scale: 1.86, focusPoint: searchMacroFocus)
        } else if t < 6.92 {
            // Smoothly widen & tilt down to `1.46x` to reveal all 3 multi-type cards with `"Popback"` highlighted!
            let p = easeInOutQuart(normalizedProgress(at: t, from: 6.40, to: 6.92))
            return CameraFrame(
                scale: lerp(1.86, 1.46, p),
                focusPoint: lerpPoint(searchMacroFocus, searchResultsFocus, p)
            )
        } else if t < 8.15 {
            return CameraFrame(scale: 1.46, focusPoint: searchResultsFocus)
        } else if t < 8.85 {
            // Pan & zoom onto Card #1 (`Release checklist`) at `1.56x` for Direct Paste selection!
            let p = easeInOutQuart(normalizedProgress(at: t, from: 8.15, to: 8.85))
            return CameraFrame(
                scale: lerp(1.46, 1.56, p),
                focusPoint: lerpPoint(searchResultsFocus, selectCardFocus, p)
            )
        } else if t < 9.58 {
            return CameraFrame(scale: 1.56, focusPoint: selectCardFocus)
        } else if t < 10.12 {
            // Whip-pan upward onto the Editor Input Box at `1.68x` right as the panel auto-closes and text pastes!
            let p = easeInOutQuart(normalizedProgress(at: t, from: 9.58, to: 10.12))
            return CameraFrame(
                scale: lerp(1.56, 1.68, p),
                focusPoint: lerpPoint(selectCardFocus, pastedInputFocus, p)
            )
        } else if t < 11.45 {
            return CameraFrame(scale: 1.68, focusPoint: pastedInputFocus)
        } else if t < 12.25 {
            // Pull back smoothly from `1.68x` input close-up into `1.30x` Quick Look framing.
            let p = easeInOutQuart(normalizedProgress(at: t, from: 11.45, to: 12.25))
            return CameraFrame(
                scale: lerp(1.68, 1.30, p),
                focusPoint: lerpPoint(pastedInputFocus, quickLookColorFocus, p)
            )
        } else if t < 13.65 {
            return CameraFrame(scale: 1.30, focusPoint: quickLookColorFocus)
        } else if t < 14.10 {
            // Track Quick Look rightward onto Card #3 (`Brand Preview`).
            let p = easeInOutQuart(normalizedProgress(at: t, from: 13.65, to: 14.10))
            return CameraFrame(
                scale: 1.30,
                focusPoint: lerpPoint(quickLookColorFocus, quickLookImageFocus, p)
            )
        } else if t < 14.85 {
            return CameraFrame(scale: 1.30, focusPoint: quickLookImageFocus)
        } else if t < 15.85 {
            // Push into `1.54x` on Colored Pinboard Tabs across the Day-to-Night cross-dissolve!
            let p = easeInOutQuart(normalizedProgress(at: t, from: 14.85, to: 15.85))
            return CameraFrame(
                scale: lerp(1.30, 1.54, p),
                focusPoint: lerpPoint(quickLookImageFocus, pinboardFocus, p)
            )
        } else if t < 17.85 {
            return CameraFrame(scale: 1.54, focusPoint: pinboardFocus)
        } else if t < 18.55 {
            // Glide upward to `1.34x` framing the Editor Input Box and floating Clip Queue side by side.
            let p = easeInOutQuart(normalizedProgress(at: t, from: 17.85, to: 18.55))
            return CameraFrame(
                scale: lerp(1.54, 1.34, p),
                focusPoint: lerpPoint(pinboardFocus, clipQueueFocus, p)
            )
        } else if t < 20.45 {
            // Subtle punch-in from `1.34x` to `1.38x` during sequential `⌘V` queue pastes.
            let nudge = easeOutCubic(normalizedProgress(at: t, from: 18.90, to: 19.95))
            return CameraFrame(
                scale: lerp(1.34, 1.38, nudge),
                focusPoint: clipQueueFocus
            )
        } else if t < 21.05 {
            // Smooth zoom-out to `1.0x` into the closing Brand Curtain.
            let p = easeInOutQuart(normalizedProgress(at: t, from: 20.45, to: 21.05))
            return CameraFrame(
                scale: lerp(1.38, 1.0, p),
                focusPoint: lerpPoint(clipQueueFocus, wideFocus, p)
            )
        } else {
            return CameraFrame(scale: 1.0, focusPoint: wideFocus)
        }
    }

    /// Computes smooth virtual pointer motion and dual-ring click ripples across interactive moments.
    private static func updateCursorAndRipples(at t: Double, director: StageDirectorModel) {
        // Hide pointer during Intro, Quick Look / Direct Paste keyboard landings, Clip Queue finale, and Outro.
        let visibleWindow1 = min(
            normalizedProgress(at: t, from: 1.85, to: 2.15),
            1.0 - normalizedProgress(at: t, from: 9.65, to: 9.92)
        )
        let visibleWindow2 = min(
            normalizedProgress(at: t, from: 15.65, to: 15.95),
            1.0 - normalizedProgress(at: t, from: 17.55, to: 17.90)
        )
        director.cursorOpacity = max(0, max(visibleWindow1, visibleWindow2))

        if director.cursorOpacity <= 0.005 {
            director.clickRippleProgress = nil
            director.cursorScale = 1.0
            return
        }

        if t < 3.20 {
            director.cursorPosition = StageTarget.home
        } else if t < 3.80 {
            let p = easeInOutQuart(normalizedProgress(at: t, from: 3.20, to: 3.80))
            director.cursorPosition = lerpPoint(StageTarget.home, StageTarget.leftEdgeScrollTab, p)
        } else if t < 4.18 {
            director.cursorPosition = StageTarget.leftEdgeScrollTab
        } else if t < 4.72 {
            let p = easeInOutQuart(normalizedProgress(at: t, from: 4.18, to: 4.72))
            director.cursorPosition = lerpPoint(StageTarget.leftEdgeScrollTab, StageTarget.postScrollReset, p)
        } else if t < 5.38 {
            let p = easeInOutQuart(normalizedProgress(at: t, from: 4.78, to: 5.38))
            director.cursorPosition = lerpPoint(StageTarget.postScrollReset, StageTarget.searchFieldInput, p)
        } else if t < 7.55 {
            director.cursorPosition = StageTarget.searchFieldInput
        } else if t < 7.98 {
            let p = easeInOutQuart(normalizedProgress(at: t, from: 7.55, to: 7.98))
            director.cursorPosition = lerpPoint(StageTarget.searchFieldInput, StageTarget.searchFieldClear, p)
        } else if t < 8.30 {
            director.cursorPosition = StageTarget.searchFieldClear
        } else if t < 9.22 {
            // Glide directly onto Card #1 (`Release checklist`) to select & paste it into the editor!
            let p = easeInOutQuart(normalizedProgress(at: t, from: 8.30, to: 9.22))
            director.cursorPosition = lerpPoint(StageTarget.searchFieldClear, StageTarget.firstHistoryCard, p)
        } else if t < 10.00 {
            director.cursorPosition = StageTarget.firstHistoryCard
        } else if t < 16.20 {
            let p = easeInOutQuart(normalizedProgress(at: t, from: 15.65, to: 16.20))
            director.cursorPosition = lerpPoint(StageTarget.home, StageTarget.snippetsPinboardTab, p)
        } else {
            director.cursorPosition = StageTarget.snippetsPinboardTab
        }

        /// Click cues `(timestamp, stageTarget)` triggering dual-ring ripples and tactile pointer bounce.
        let clicks: [(time: Double, origin: CGPoint)] = [
            (3.85, StageTarget.leftEdgeScrollTab),
            (5.42, StageTarget.searchFieldInput),
            (8.02, StageTarget.searchFieldClear),
            // Double-click on Card #1 (`Release checklist`) to trigger direct paste into the editor!
            (9.30, StageTarget.firstHistoryCard),
            (9.46, StageTarget.firstHistoryCard),
            (16.24, StageTarget.snippetsPinboardTab),
        ]

        director.clickRippleProgress = nil
        director.cursorScale = 1.0
        for click in clicks.reversed() {
            let dt = t - click.time
            if dt >= 0 && dt <= 0.44 {
                director.clickRippleOrigin = click.origin
                director.clickRippleProgress = dt / 0.44
                if dt < 0.13 {
                    director.cursorScale = 1.0 - 0.15 * CGFloat(sin((dt / 0.13) * .pi))
                }
                break
            }
        }
    }

    /// Resolves the active 3D keycap shortcut toast at timestamp `t`, if any.
    private static func activeKeycapHUD(at t: Double, isChinese: Bool) -> KeycapHUD? {
        /// Timed shortcut cues `(start, end, keys, enLabel, zhLabel)`.
        let cues: [(Double, Double, [String], String, String)] = [
            (1.12, 1.92, ["⇧", "⌘", "V"], "Open History", "呼出剪贴板历史"),
            (9.26, 10.22, ["↩"], "Direct Paste Selected Card", "双击或回车直接粘贴到输入框"),
            (12.18, 12.96, ["Space"], "Quick Look", "空格快速预览"),
            (13.58, 14.32, ["→"], "Switch Card", "跨卡片无缝切换"),
            (17.05, 17.78, ["⌘", "3"], "Switch Pinboard", "快捷键切换钉板"),
            (18.22, 18.84, ["⌃", "⌘", "C"], "Start Clip Queue", "开启剪贴队列"),
            (18.90, 19.56, ["⌘", "V"], "Paste #1 in Order", "按序粘贴第 1 项"),
            (19.76, 20.46, ["⌘", "V"], "Paste #2 in Order", "按序粘贴第 2 项"),
        ]

        for (start, end, keys, en, zh) in cues where t >= start && t <= end {
            let enter = springPop(normalizedProgress(at: t, from: start, to: start + 0.18))
            let exit = easeInOutQuart(normalizedProgress(at: t, from: end - 0.18, to: end))
            let opacity = min(1, normalizedProgress(at: t, from: start, to: start + 0.12)) * (1 - exit)
            let scale = lerp(0.88, 1.0, enter) * lerp(1.0, 0.94, exit)
            return KeycapHUD(keys: keys, label: isChinese ? zh : en, opacity: opacity, scale: scale)
        }
        return nil
    }

    /// Resolves the localized top chapter caption pill and fade envelope for timestamp `t`.
    private static func activeChapterCaption(at t: Double, isChinese: Bool) -> (ChapterCaption, Double)? {
        /// 6-chapter windows `(start, end, step, symbol, enTitle, zhTitle)`.
        let chapters: [(Double, Double, Int, String, String, String)] = [
            (
                1.25, 4.65, 1, "clock.arrow.circlepath",
                "Instant Clipboard History · Multi-Type Cards & One-Click Scroll to Start",
                "毫秒级剪贴板历史 · 多类型卡片流与贴边一键回到最新"
            ),
            (
                4.80, 8.30, 2, "magnifyingglass",
                "Async Background Search · Smooth Debounce & Instant Keyword Highlight",
                "后台异步防抖搜索 · 打字零卡顿与多类型关键词即时高亮"
            ),
            (
                8.45, 11.85, 3, "arrow.turn.up.left",
                "One-Step Direct Paste · Pick Any Card to Paste Straight into Active Input",
                "选中即贴回输入框 · 双击或回车自动收起面板并直达光标"
            ),
            (
                12.05, 15.10, 4, "eye",
                "Anchored Quick Look · Inspect Colors, Rich Text, Images & Files with Space",
                "锚定空格快速预览 · 色卡参数、富文本、高清图片与文件组"
            ),
            (
                15.35, 17.95, 5, "pin.fill",
                "Curated Color Pinboards · Seamless Light & Dark Appearance",
                "彩色圆点分类钉板 · 明暗主题光影无缝适配"
            ),
            (
                18.20, 20.80, 6, "list.number",
                "Sequential Clip Queue · Copy Once, Press ⌘V to Paste in Exact Order",
                "Clip Queue 剪贴队列 · 连续收集，按 ⌘V 依次顺序出队粘贴"
            ),
        ]

        for (start, end, step, symbol, en, zh) in chapters where t >= start && t <= end {
            let fadeIn = easeOutCubic(normalizedProgress(at: t, from: start, to: start + 0.22))
            let fadeOut = easeInOutQuart(normalizedProgress(at: t, from: end - 0.22, to: end))
            let opacity = fadeIn * (1 - fadeOut)
            return (
                ChapterCaption(
                    step: step,
                    totalSteps: 6,
                    symbolName: symbol,
                    title: isChinese ? zh : en
                ),
                opacity
            )
        }
        return nil
    }

    // MARK: - Adaptive Supersampled Rasterization, Camera Framing & Layer Compositing

    /// Flushes SwiftUI `.onChange`, `.task`, `LazyHGrid`, `onGeometryChange`, and AppKit scroll positions.
    private static func settleViews(
        stageHost: NSHostingView<some View>,
        hudHost: NSHostingView<some View>,
        scrollX: CGFloat,
        milliseconds: Int = 0
    ) async {
        applyWithinWindowBlending(to: stageHost)
        applyWithinWindowBlending(to: hudHost)
        stageHost.layoutSubtreeIfNeeded()
        hudHost.layoutSubtreeIfNeeded()
        if milliseconds > 0 {
            try? await Task.sleep(for: .milliseconds(milliseconds))
            applyWithinWindowBlending(to: stageHost)
            applyWithinWindowBlending(to: hudHost)
            stageHost.layoutSubtreeIfNeeded()
            hudHost.layoutSubtreeIfNeeded()
        }
        applyHorizontalScrollOffset(scrollX, in: stageHost)
        stageHost.layoutSubtreeIfNeeded()
    }

    /// Rasterizes the desktop stage at exact `camera.scale` pixel density (`1.0x...2.0x`), crops to the camera viewport, and overlays screen-space HUDs.
    private static func captureCompositedFrame(
        stageHost: NSHostingView<some View>,
        stageWindow: NSWindow,
        hudHost: NSHostingView<some View>,
        hudWindow: NSWindow,
        director: StageDirectorModel,
        isDark: Bool,
        scrollX: CGFloat,
        needsAsyncSettle: Bool,
        frameIndex: Int
    ) async throws -> CGImage {
        let appearanceName: NSAppearance.Name = isDark ? .darkAqua : .aqua
        var appearanceChanged = false
        if stageWindow.appearance?.name != appearanceName {
            let appearance = NSAppearance(named: appearanceName)
            stageWindow.appearance = appearance
            hudWindow.appearance = appearance
            stageWindow.backgroundColor = isDark
                ? NSColor(srgbRed: 0.090, green: 0.082, blue: 0.078, alpha: 1.0)
                : NSColor(srgbRed: 0.961, green: 0.949, blue: 0.933, alpha: 1.0)
            appearanceChanged = true
        }

        await settleViews(
            stageHost: stageHost,
            hudHost: hudHost,
            scrollX: scrollX,
            milliseconds: (needsAsyncSettle || appearanceChanged) ? 24 : 0
        )

        // Short-circuit stage rasterization when the opaque intro/outro brand curtain covers 100% of the viewport.
        if director.brandCurtainOpacity >= 0.998 {
            return try rasterizeView(hudHost, pixelWidth: Spec.width, pixelHeight: Spec.height, frameIndex: frameIndex)
        }

        /// Adaptive vector supersampling factor matching `camera.scale` (`1.0...2.0`) so macro close-ups stay 1:1 pixel-sharp.
        let adaptiveScale = min(Spec.maxCaptureScale, max(1.0, Double(director.camera.scale)))
        /// Supersampled stage pixel width.
        let stagePixelW = Int((Double(Spec.width) * adaptiveScale).rounded())
        /// Supersampled stage pixel height.
        let stagePixelH = Int((Double(Spec.height) * adaptiveScale).rounded())

        /// Desktop + Popback panel capture rasterized directly at `adaptiveScale`.
        let stageImage = try rasterizeView(
            stageHost,
            pixelWidth: stagePixelW,
            pixelHeight: stagePixelH,
            frameIndex: frameIndex
        )
        /// Optional `1x` native screen-space HUD capture.
        let hudImage = director.hasVisibleHUD
            ? try rasterizeView(hudHost, pixelWidth: Spec.width, pixelHeight: Spec.height, frameIndex: frameIndex)
            : nil

        return try compositeCameraAndHUD(
            stageImage: stageImage,
            hudImage: hudImage,
            camera: director.camera,
            frameIndex: frameIndex
        )
    }

    /// Captures an `NSView` (`1280x800` logical points) into a `CGImage` of `(pixelWidth x pixelHeight)` pixels.
    private static func rasterizeView(
        _ view: NSView,
        pixelWidth: Int,
        pixelHeight: Int,
        frameIndex: Int
    ) throws -> CGImage {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw VideoRenderError.frameCaptureFailed(frameIndex)
        }
        bitmap.size = Spec.stageSize
        view.cacheDisplay(in: view.bounds, to: bitmap)

        guard let cgImage = bitmap.cgImage else {
            throw VideoRenderError.frameCaptureFailed(frameIndex)
        }
        return cgImage
    }

    /// Applies clamped camera zoom & focal framing to `stageImage` and overlays screen-space HUDs into a `1280x800` frame.
    private static func compositeCameraAndHUD(
        stageImage: CGImage,
        hudImage: CGImage?,
        camera: CameraFrame,
        frameIndex: Int
    ) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: nil,
            width: Spec.width,
            height: Spec.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw VideoRenderError.frameCaptureFailed(frameIndex)
        }
        context.interpolationQuality = .high

        let canvasW = CGFloat(Spec.width)
        let canvasH = CGFloat(Spec.height)
        let scale = max(1.0, camera.scale)
        let drawW = canvasW * scale
        let drawH = canvasH * scale

        let focusCGX = camera.focusPoint.x
        let focusCGY = canvasH - camera.focusPoint.y

        let rawOriginX = canvasW * 0.5 - focusCGX * scale
        let rawOriginY = canvasH * 0.5 - focusCGY * scale
        let drawX = min(0, max(canvasW - drawW, rawOriginX))
        let drawY = min(0, max(canvasH - drawH, rawOriginY))

        context.draw(stageImage, in: CGRect(x: drawX, y: drawY, width: drawW, height: drawH))

        if let hudImage {
            context.draw(hudImage, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        }

        guard let output = context.makeImage() else {
            throw VideoRenderError.frameCaptureFailed(frameIndex)
        }
        return output
    }

    /// Drives the history card shelf's underlying `NSScrollView` to `offsetX` so scroll frames and the flush edge tab animate smoothly.
    private static func applyHorizontalScrollOffset(_ offsetX: CGFloat, in rootView: NSView) {
        guard let cardScrollView = findCardShelfScrollView(in: rootView) else { return }
        let clipView = cardScrollView.contentView
        let currentOrigin = clipView.bounds.origin
        if abs(currentOrigin.x - offsetX) > 0.25 {
            clipView.scroll(to: NSPoint(x: offsetX, y: currentOrigin.y))
            cardScrollView.reflectScrolledClipView(clipView)
        }
    }

    /// Recursively finds the primary horizontal `NSScrollView` hosting the cards (`height > 120pt`).
    private static func findCardShelfScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView, scrollView.bounds.height > 120 {
            return scrollView
        }
        for subview in view.subviews {
            if let found = findCardShelfScrollView(in: subview) {
                return found
            }
        }
        return nil
    }

    /// Forces `NSVisualEffectView` materials to composite deterministically inside offscreen windows.
    private static func applyWithinWindowBlending(to view: NSView) {
        if let effectView = view as? NSVisualEffectView {
            effectView.blendingMode = .withinWindow
            effectView.state = .active
        }
        for subview in view.subviews {
            applyWithinWindowBlending(to: subview)
        }
    }

    /// Alpha-composites `top` over `bottom` in sRGB space for smooth day-to-night cross-dissolves.
    private static func blendImages(
        bottom: CGImage,
        top: CGImage,
        alpha: Double,
        frameIndex: Int
    ) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: nil,
            width: Spec.width,
            height: Spec.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw VideoRenderError.frameCaptureFailed(frameIndex)
        }
        let rect = CGRect(x: 0, y: 0, width: Spec.width, height: Spec.height)
        context.draw(bottom, in: rect)
        context.saveGState()
        context.setAlpha(CGFloat(min(max(alpha, 0), 1)))
        context.draw(top, in: rect)
        context.restoreGState()
        guard let blended = context.makeImage() else {
            throw VideoRenderError.frameCaptureFailed(frameIndex)
        }
        return blended
    }

    /// High-interpolation downscaler producing crisp `880x550` GIF frames.
    private static func downscaleImage(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    // MARK: - H.264 MP4 & Animated GIF Encoders

    /// Streaming `AVAssetWriter` H.264 encoder writing directly from `CGImage` frames.
    private final class MP4StreamEncoder {
        private let writer: AVAssetWriter
        private let input: AVAssetWriterInput
        private let adaptor: AVAssetWriterInputPixelBufferAdaptor
        private let width: Int
        private let height: Int
        private let fps: Int32
        private let colorSpace = CGColorSpaceCreateDeviceRGB()
        private let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        /// Creates and starts an H.264 MP4 writer session at `outputURL`.
        init(outputURL: URL, width: Int, height: Int, fps: Int32) throws {
            self.width = width
            self.height = height
            self.fps = fps
            self.writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: Spec.mp4AverageBitRate,
                    AVVideoMaxKeyFrameIntervalKey: Int(fps),
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ]
            self.input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            self.input.expectsMediaDataInRealTime = false

            let bufferAttributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ]
            self.adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: bufferAttributes
            )

            guard writer.canAdd(input) else {
                throw VideoRenderError.mp4EncodingFailed("Cannot attach H.264 writer input")
            }
            writer.add(input)
            guard writer.startWriting() else {
                throw VideoRenderError.mp4EncodingFailed(writer.error?.localizedDescription ?? "startWriting failed")
            }
            writer.startSession(atSourceTime: .zero)
        }

        /// Appends one `CGImage` frame at presentation timestamp `frameIndex / fps`.
        func append(image: CGImage, frameIndex: Int) throws {
            while !input.isReadyForMoreMediaData {
                Thread.sleep(forTimeInterval: 0.002)
            }
            guard let pool = adaptor.pixelBufferPool else {
                throw VideoRenderError.mp4EncodingFailed("Missing CVPixelBufferPool")
            }
            var pixelBufferOut: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBufferOut)
            guard status == kCVReturnSuccess, let pixelBuffer = pixelBufferOut else {
                throw VideoRenderError.mp4EncodingFailed("CVPixelBuffer allocation failed (\(status))")
            }

            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                if let context = CGContext(
                    data: baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                ) {
                    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

            let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
            guard adaptor.append(pixelBuffer, withPresentationTime: pts) else {
                throw VideoRenderError.mp4EncodingFailed(writer.error?.localizedDescription ?? "append failed")
            }
        }

        /// Finalizes the MP4 container asynchronously.
        func finish() async throws {
            input.markAsFinished()
            await writer.finishWriting()
            if writer.status != .completed {
                throw VideoRenderError.mp4EncodingFailed(writer.error?.localizedDescription ?? "finishWriting incomplete")
            }
        }
    }

    /// Writes an infinitely looping animated GIF via macOS native ImageIO (`CGImageDestination`).
    private static func encodeAnimatedGIF(frames: [CGImage], frameDelay: Double, to outputURL: URL) throws {
        guard !frames.isEmpty,
              let destination = CGImageDestinationCreateWithURL(
                  outputURL as CFURL,
                  UTType.gif.identifier as CFString,
                  frames.count,
                  nil
              ) else {
            throw VideoRenderError.gifEncodingFailed
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0,
            ],
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: frameDelay,
                kCGImagePropertyGIFUnclampedDelayTime: frameDelay,
            ],
        ]

        for frame in frames {
            CGImageDestinationAddImage(destination, frame, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw VideoRenderError.gifEncodingFailed
        }
    }
}

// MARK: - SwiftUI Stage & Screen-Space HUD Views

/// Untransformed `1280x800` studio desktop hosting the simulated editor, live Popback panels, Quick Look, and virtual pointer.
private struct DemoDesktopStageView: View {
    let director: DebugDemoVideoRenderer.StageDirectorModel
    @Bindable var quickLookSession: QuickLookSession
    let isChinese: Bool

    @Environment(AppState.self) private var appState

    private var activeScheme: ColorScheme {
        director.isDarkAppearance ? .dark : .light
    }

    var body: some View {
        ZStack(alignment: .top) {
            StudioWallpaperBackground(isDark: director.isDarkAppearance)

            // Simulated macOS top menu bar (`0...28pt`)
            SimulatedMenuBarView(isDark: director.isDarkAppearance, pulse: director.menuBarPulse)

            // Simulated Markdown workspace window positioned tightly above the bottom History Panel (`22pt` gap!),
            // shifting smoothly left & slightly up in Scene 6 to sit side-by-side with Clip Queue.
            SimulatedNotesEditorWindow(
                isDark: director.isDarkAppearance,
                isChinese: isChinese,
                inputFocusGlow: director.editorInputFocusGlow,
                pastedBlocks: director.pastedEditorBlocks
            )
            .offset(
                x: -148 * CGFloat(director.clipQueueProgress),
                y: -34 * CGFloat(director.clipQueueProgress)
            )
            .padding(.top, DebugDemoVideoRenderer.Spec.editorTopPadding)

            // Top-right floating Clip Queue window in Scene 6 (aligned cleanly with the shifted editor)
            if director.clipQueueProgress > 0.005 {
                HStack {
                    Spacer()
                    ClipQueueView(queue: appState.clipQueue)
                        .frame(width: 306, height: 226)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(
                                    director.isDarkAppearance ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                                    lineWidth: 0.8
                                )
                        )
                        .shadow(color: .black.opacity(0.24), radius: 22, y: 10)
                        .scaleEffect(0.92 + 0.08 * CGFloat(director.clipQueueProgress), anchor: .topTrailing)
                        .opacity(director.clipQueueProgress)
                }
                .padding(.top, 126)
                .padding(.trailing, 38)
            }

            // Spotlight vignette backdrop when Quick Look is active (Scene 4)
            if director.quickLookProgress > 0.005 {
                Color.black
                    .opacity((director.isDarkAppearance ? 0.34 : 0.18) * director.quickLookProgress)
                    .ignoresSafeArea()
            }

            // Bottom sliding Popback HistoryPanelView (`y = 496...800`)
            VStack(spacing: 0) {
                Spacer(minLength: 0)

                HistoryPanelView()
                    .frame(
                        width: DebugDemoVideoRenderer.Spec.stageSize.width,
                        height: DebugDemoVideoRenderer.Spec.panelHeight
                    )
                    .clipShape(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 14,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: 14,
                            style: .continuous
                        )
                    )
                    .overlay(alignment: .top) {
                        UnevenRoundedRectangle(
                            topLeadingRadius: 14,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: 14,
                            style: .continuous
                        )
                        .strokeBorder(
                            director.isDarkAppearance ? Color.white.opacity(0.15) : Color.black.opacity(0.10),
                            lineWidth: 0.8
                        )
                    }
                    .shadow(color: .black.opacity(director.isDarkAppearance ? 0.42 : 0.16), radius: 20, y: -4)
                    .offset(y: director.panelYOffset)
                    .opacity(director.panelOpacity)
            }

            // Anchored Quick Look popover with downward speech pointer above the selected card (Scene 4)
            if director.quickLookProgress > 0.005 {
                AnchoredDemoQuickLookOverlay(
                    session: quickLookSession,
                    centerX: director.quickLookCenterX,
                    bubbleSize: director.quickLookSize,
                    progress: director.quickLookProgress,
                    isDark: director.isDarkAppearance
                )
            }

            // Click ripple & virtual macOS pointer inside stage space so clicks stay locked to exact UI targets
            if let ripple = director.clickRippleProgress {
                ClickRippleEffectView(progress: ripple)
                    .position(director.clickRippleOrigin)
            }

            if director.cursorOpacity > 0.01 {
                VirtualMacCursorView()
                    .scaleEffect(director.cursorScale, anchor: .topLeading)
                    .opacity(director.cursorOpacity)
                    .position(
                        x: director.cursorPosition.x + 11,
                        y: director.cursorPosition.y + 14
                    )
            }
        }
        .frame(
            width: DebugDemoVideoRenderer.Spec.stageSize.width,
            height: DebugDemoVideoRenderer.Spec.stageSize.height
        )
        .clipped()
        .environment(\.colorScheme, activeScheme)
    }
}

/// Transparent screen-space overlay composited after CoreGraphics camera zoom/pan.
private struct DemoHUDOverlayView: View {
    let director: DebugDemoVideoRenderer.StageDirectorModel
    let isChinese: Bool

    var body: some View {
        ZStack {
            Color.clear

            VStack(spacing: 0) {
                if let caption = director.caption, director.captionOpacity > 0.01 {
                    ChapterCaptionPillView(caption: caption, isDark: director.isDarkAppearance)
                        .opacity(director.captionOpacity)
                        .scaleEffect(0.96 + 0.04 * CGFloat(director.captionOpacity))
                        .padding(.top, 38)
                }

                Spacer(minLength: 0)

                // Keep keystroke caster consistently anchored near bottom-center screen space so it never collides
                // with Quick Look popovers or magnified navigation bars during macro zooms.
                if let hud = director.keycapHUD, hud.opacity > 0.01 {
                    KeycapShortcutHUDView(hud: hud, isDark: director.isDarkAppearance)
                        .opacity(hud.opacity)
                        .scaleEffect(hud.scale)
                        .padding(.bottom, 30)
                }
            }

            if director.brandCurtainOpacity > 0.005 {
                BrandCurtainOverlayView(
                    isChinese: isChinese,
                    scale: director.brandCurtainScale
                )
                .opacity(director.brandCurtainOpacity)
            }
        }
        .environment(\.colorScheme, director.isDarkAppearance ? .dark : .light)
    }
}

/// Warm ivory (day) and obsidian-ember (night) studio desktop wallpaper backdrop.
private struct StudioWallpaperBackground: View {
    let isDark: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [
                        Color(red: 0.094, green: 0.086, blue: 0.082),
                        Color(red: 0.133, green: 0.114, blue: 0.106),
                        Color(red: 0.102, green: 0.110, blue: 0.118),
                    ]
                    : [
                        Color(red: 0.969, green: 0.953, blue: 0.933),
                        Color(red: 0.945, green: 0.922, blue: 0.894),
                        Color(red: 0.929, green: 0.937, blue: 0.929),
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    DesignTokens.Brand.accent.opacity(isDark ? 0.16 : 0.12),
                    Color.clear,
                ],
                center: .topTrailing,
                startRadius: 40,
                endRadius: 620
            )

            RadialGradient(
                colors: [
                    Color(red: 0.165, green: 0.522, blue: 0.486).opacity(isDark ? 0.13 : 0.09),
                    Color.clear,
                ],
                center: .bottomLeading,
                startRadius: 30,
                endRadius: 560
            )
        }
        .ignoresSafeArea()
    }
}

/// Minimal simulated macOS menu bar anchoring the desktop context and highlighting Popback's status icon.
private struct SimulatedMenuBarView: View {
    let isDark: Bool
    let pulse: Double

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "apple.logo")
                .font(.system(size: 13, weight: .semibold))
            Text("Notes")
                .font(.system(size: 13, weight: .bold))
            Group {
                Text("File")
                Text("Edit")
                Text("Format")
                Text("Window")
            }
            .font(.system(size: 13, weight: .regular))
            .opacity(0.82)

            Spacer()

            ZStack {
                if pulse > 0.02 {
                    Circle()
                        .fill(DesignTokens.Brand.accent.opacity(0.28 * pulse))
                        .frame(width: 24 + 6 * CGFloat(pulse), height: 24 + 6 * CGFloat(pulse))
                }
                Image(DesignTokens.MenuBar.iconAssetName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 15, height: 15)
                    .foregroundStyle(pulse > 0.05 ? DesignTokens.Brand.accent : .primary)
            }

            Image(systemName: "wifi")
                .font(.system(size: 12, weight: .medium))
                .opacity(0.8)
            Text("9:41 AM")
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(isDark ? Color.white.opacity(0.90) : Color.black.opacity(0.84))
        .padding(.horizontal, 18)
        .frame(height: 28)
        .background(isDark ? Color.black.opacity(0.36) : Color.white.opacity(0.56))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                .frame(height: 0.5)
        }
    }
}

/// Simulated workspace window (`Release Notes.md`) featuring a distinct focused input field right above Popback's shelf.
private struct SimulatedNotesEditorWindow: View {
    let isDark: Bool
    let isChinese: Bool
    let inputFocusGlow: Double
    let pastedBlocks: [DebugDemoVideoRenderer.EditorPastedBlock]

    private var windowFillColor: Color {
        isDark
            ? Color(red: 0.135, green: 0.128, blue: 0.122).opacity(0.95)
            : Color(red: 0.988, green: 0.982, blue: 0.972).opacity(0.96)
    }

    private var windowStrokeColor: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
    }

    private var caretPlaceholderText: String {
        if pastedBlocks.isEmpty {
            return isChinese
                ? "输入框已聚焦 — 从下方历史卡片选中即贴…"
                : "Input focused — select any clip below to paste straight here…"
        }
        return isChinese
            ? "继续输入或按 ⌘V 顺序粘贴队列下一项…"
            : "Continue typing or press ⌘V for next queued clip…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            windowTitleBar
            Divider().opacity(0.5)
            VStack(alignment: .leading, spacing: 10) {
                headerRow
                focusedInputBox
            }
            .padding(16)
        }
        .frame(width: 646, height: 314)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(windowFillColor))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(windowStrokeColor, lineWidth: 0.8))
        .shadow(color: .black.opacity(isDark ? 0.38 : 0.10), radius: 22, y: 8)
    }

    private var windowTitleBar: some View {
        HStack(spacing: 8) {
            Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 11, height: 11)
            Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 11, height: 11)
            Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 11, height: 11)

            Spacer()

            HStack(spacing: 5) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DesignTokens.Brand.accent)
                Text("Release Notes.md")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Spacer()
            Color.clear.frame(width: 48, height: 1)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.025))
    }

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(isChinese ? "# Popback v0.4 发布备忘" : "# Popback v0.4 Release Brief")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(isDark ? Color.white.opacity(0.92) : Color(red: 0.15, green: 0.13, blue: 0.12))

            Spacer()

            if inputFocusGlow > 0.05 && !pastedBlocks.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                    Text(isChinese ? "已粘贴到当前光标" : "Pasted at Cursor")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(DesignTokens.Brand.accent)
                .opacity(inputFocusGlow)
            }
        }
    }

    private var focusedInputBox: some View {
        let strokeOpacity = 0.22 + 0.55 * inputFocusGlow
        let strokeWidth: CGFloat = 1.0 + 0.8 * CGFloat(inputFocusGlow)
        let boxFill: Color = isDark ? Color.black.opacity(0.28) : Color.white.opacity(0.92)

        return VStack(alignment: .leading, spacing: 8) {
            ForEach(pastedBlocks) { block in
                pastedRow(block)
            }
            caretPromptRow
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(boxFill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DesignTokens.Brand.accent.opacity(strokeOpacity), lineWidth: strokeWidth)
        )
        .shadow(color: DesignTokens.Brand.accent.opacity(0.14 * inputFocusGlow), radius: 10, y: 2)
    }

    private func pastedRow(_ block: DebugDemoVideoRenderer.EditorPastedBlock) -> some View {
        let fontDesign: Font.Design = block.isMonospaced ? .monospaced : .default
        let fillOpacity = 0.20 * block.highlightOpacity
        let borderOpacity = 0.38 * block.highlightOpacity + 0.12
        let clampedReveal = min(1, max(0, block.revealProgress))
        let yOffset = (1 - CGFloat(block.revealProgress)) * 10

        return HStack(spacing: 8) {
            Text(block.badge)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(DesignTokens.Brand.accent)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(DesignTokens.Brand.accent.opacity(0.15)))

            Text(block.text)
                .font(.system(size: 12.5, weight: .medium, design: fontDesign))
                .foregroundStyle(.primary.opacity(0.92))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DesignTokens.Brand.accent.opacity(fillOpacity)))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(DesignTokens.Brand.accent.opacity(borderOpacity), lineWidth: 1)
        )
        .opacity(clampedReveal)
        .offset(y: yOffset)
    }

    private var caretPromptRow: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1)
                .fill(DesignTokens.Brand.accent)
                .frame(width: 2, height: 16)
            Text(caretPlaceholderText)
                .font(.system(size: 12.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 2)
    }
}

/// Anchored Quick Look card surface with a downward pointer triangle aligned above the selected shelf card.
private struct AnchoredDemoQuickLookOverlay: View {
    @Bindable var session: QuickLookSession
    let centerX: CGFloat
    let bubbleSize: CGSize
    let progress: Double
    let isDark: Bool

    var body: some View {
        let panelTopY = DebugDemoVideoRenderer.Spec.stageSize.height - DebugDemoVideoRenderer.Spec.panelHeight
        let bubbleCenterY = panelTopY - bubbleSize.height / 2 + 34

        VStack(spacing: 0) {
            ClipboardQuickLookView(
                session: session,
                showsBackdrop: false,
                onClose: {},
                onPaste: { _ in }
            )
            .frame(width: bubbleSize.width, height: bubbleSize.height)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.QuickLook.cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.QuickLook.cornerRadius, style: .continuous)
                    .strokeBorder(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.10), lineWidth: 0.8)
            )

            QuickLookDownwardPointerTriangle()
                .fill(isDark ? Color(white: 0.16) : Color(red: 0.97, green: 0.96, blue: 0.95))
                .frame(width: 20, height: 10)
        }
        .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
        .scaleEffect(0.90 + 0.10 * CGFloat(progress), anchor: .bottom)
        .opacity(min(1, max(0, progress)))
        .position(x: centerX, y: bubbleCenterY)
    }
}

/// Downward triangle indicator beneath the Quick Look popover.
private struct QuickLookDownwardPointerTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Top floating frosted chapter pill showing step dots, icon, and scene caption.
private struct ChapterCaptionPillView: View {
    let caption: DebugDemoVideoRenderer.ChapterCaption
    let isDark: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(1...caption.totalSteps, id: \.self) { index in
                    Capsule()
                        .fill(
                            index == caption.step
                                ? DesignTokens.Brand.accent
                                : (isDark ? Color.white.opacity(0.24) : Color.black.opacity(0.16))
                        )
                        .frame(width: index == caption.step ? 14 : 5, height: 5)
                }
            }

            Image(systemName: caption.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.Brand.accent)

            Text(caption.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.94) : Color(white: 0.14))
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(isDark ? Color(white: 0.14).opacity(0.94) : Color.white.opacity(0.94))
        )
        .overlay(
            Capsule()
                .strokeBorder(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.09), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(isDark ? 0.34 : 0.10), radius: 14, y: 5)
    }
}

/// Tactile 3D macOS keycap toast visualizing keyboard shortcuts during transitions.
private struct KeycapShortcutHUDView: View {
    let hud: DebugDemoVideoRenderer.KeycapHUD
    let isDark: Bool

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(Array(hud.keys.enumerated()), id: \.offset) { _, key in
                    Text(key)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(isDark ? Color.white : Color(white: 0.15))
                        .padding(.horizontal, key.count > 1 ? 10 : 8)
                        .frame(minWidth: 28, minHeight: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isDark ? Color(white: 0.24) : Color.white)
                                .shadow(color: .black.opacity(isDark ? 0.45 : 0.14), radius: 1, y: 2)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.12), lineWidth: 0.8)
                        )
                }
            }

            Text(hud.label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isDark ? Color.white.opacity(0.90) : Color(white: 0.20))
                .padding(.trailing, 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule()
                .fill(isDark ? Color(white: 0.12).opacity(0.94) : Color(red: 0.98, green: 0.97, blue: 0.95).opacity(0.95))
        )
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Brand.accent.opacity(0.38), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
    }
}

/// Dual-ring terracotta click ripple expanding from pointer click coordinates.
private struct ClickRippleEffectView: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(DesignTokens.Brand.accent.opacity((1 - progress) * 0.88), lineWidth: 2.2)
                .frame(width: 10 + 40 * CGFloat(progress), height: 10 + 40 * CGFloat(progress))

            Circle()
                .fill(DesignTokens.Brand.accent.opacity((1 - progress) * 0.26))
                .frame(width: 8 + 24 * CGFloat(progress), height: 8 + 24 * CGFloat(progress))
        }
        .allowsHitTesting(false)
    }
}

/// Crisp vector macOS arrow pointer rendered with white halo and drop shadow.
private struct VirtualMacCursorView: View {
    var body: some View {
        ZStack {
            MacCursorArrowShape()
                .fill(Color.black.opacity(0.92))
            MacCursorArrowShape()
                .stroke(Color.white, lineWidth: 1.4)
        }
        .frame(width: 22, height: 28)
        .shadow(color: .black.opacity(0.28), radius: 3, x: 1, y: 2)
        .allowsHitTesting(false)
    }
}

/// Classic macOS pointer arrow polygon with hotspot at `(0, 0)`.
private struct MacCursorArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 1, y: 1))
        p.addLine(to: CGPoint(x: 1, y: 21))
        p.addLine(to: CGPoint(x: 6.2, y: 16.4))
        p.addLine(to: CGPoint(x: 9.8, y: 24.5))
        p.addLine(to: CGPoint(x: 12.8, y: 23.1))
        p.addLine(to: CGPoint(x: 9.2, y: 15.1))
        p.addLine(to: CGPoint(x: 16.2, y: 15.1))
        p.closeSubpath()
        return p
    }
}

/// Opening and closing brand title card creating a polished intro reveal and seamless GIF loop.
private struct BrandCurtainOverlayView: View {
    let isChinese: Bool
    let scale: CGFloat

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.976, green: 0.961, blue: 0.941),
                    Color(red: 0.953, green: 0.929, blue: 0.902),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    DesignTokens.Brand.accent.opacity(0.16),
                    Color.clear,
                ],
                center: .center,
                startRadius: 20,
                endRadius: 420
            )

            VStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 88, height: 88)
                    .shadow(color: DesignTokens.Brand.accent.opacity(0.24), radius: 18, y: 8)

                Text("Popback")
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.14, green: 0.12, blue: 0.11))

                Text(
                    isChinese
                        ? "本地优先的 macOS 剪贴板历史、彩色钉板与顺序粘贴队列"
                        : "Local-first clipboard history, color pinboards & sequential Clip Queue for macOS"
                )
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color(red: 0.40, green: 0.36, blue: 0.33))
            }
            .scaleEffect(scale)
        }
        .ignoresSafeArea()
    }
}
#endif
