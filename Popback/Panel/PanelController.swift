// Modified for Popback on 2026-11-27. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI
import SwiftData

@MainActor
@Observable
final class PanelController {
    private var panel: PopbackPanel?
    /// One check per pending presentation, cancelled as soon as dismissal starts.
    @ObservationIgnored private var presentationCheck: Task<Void, Never>?
    /// Allow the window ordering and the content slide to reach WindowServer.
    private static let presentationSettleDelay: Duration = .milliseconds(350)
    /// The panel's content with its shadow (`PanelSlideView`). Slid inside the
    /// fixed panel frame so the window itself never has to travel off screen
    /// to animate.
    private var contentHost: NSView?
    private var contentContainer: PanelContentContainer?
    private var quickLookPanel: ClipboardQuickLookPanel?
    /// Persistent session backing the active Quick Look popover across card and file switches.
    private var quickLookSession: QuickLookSession?
    /// Whether Popback was activated temporarily (for Quick Look or the pinboard editor popover)
    /// so focus should be yielded back to the source app when the panel hides.
    private var appActivatedForQuickLook = false
    /// Frontmost source application active before temporary activation brought Popback forward.
    private var quickLookPreviousApp: NSRunningApplication?
    private(set) var isVisible: Bool = false
    /// The window is still visible while its content slides out.
    private var isHiding = false
    /// `true` only while the panel is presented on screen and not currently sliding closed.
    var isActivelyPresented: Bool { isVisible && !isHiding }
    /// Whether to present again after the slide and its close callbacks finish.
    private var reopenAfterHiding = false
    /// Paste and Settings actions wait until the window has left the screen.
    private var hideCompletions: [@MainActor @Sendable () -> Void] = []
    /// Open menus can keep KeyboardShortcuts in menu-tracking mode after the panel closes.
    private let trackingMenus = NSHashTable<NSMenu>.weakObjects()
    private var clickMonitor: Any?
    private var mouseMonitor: Any?
    private var scrollMonitor: Any?
    /// Lightweight local monitor routing `.magnify` / `.smartMagnify` to Quick Look images while Quick Look is open.
    private var quickLookGestureMonitor: Any?
    private var wheelTranslator = WheelScrollTranslation.Translator()
    private var keyMonitor: Any?
    private var flagsMonitor: Any?
    /// Watches Settings > Appearance > Panel Width and Card Size while the
    /// panel is open, so a change resizes it right away.
    private var layoutSettingsObserver: NSObjectProtocol?
    private var tabHintTask: Task<Void, Never>?
    /// Where the pointer was when the keyboard last took over: the panel
    /// opening, a tab switch, an arrow key. A card under a pointer that
    /// hasn't moved since is not what the user is pointing at; it just
    /// happens to be there (or is a card from the previous tab).
    private var keyboardAnchor: NSPoint?
    var onPanelWillHide: (() -> Void)?
    weak var appState: AppState?

    /// Settings > Appearance > Animate Panel. Missing means on.
    nonisolated static let animatesPanelDefaultsKey = "animatePanel"

    /// Whether the panel slides and resizes with animation. The system Reduce
    /// Motion setting turns it off as well (#52).
    static var animatesPanel: Bool {
        let setting = UserDefaults.standard.object(forKey: animatesPanelDefaultsKey) as? Bool ?? true
        return setting && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Navigation bar (44) plus the card row. Cards fill the row, so this
    /// also sets the card size (Settings > Appearance > Card Size).
    private var baseHeight: CGFloat { PanelCardSize.panelHeight }
    /// Radius of the panel's top corners. The bottom edge sits on the screen
    /// edge (or the Dock), so only the top two corners are rounded.
    private let topCornerRadius: CGFloat = 12
    /// Transparent band above the content that its shadow draws into. The
    /// window is this much taller than the visible panel.
    private let shadowInset: CGFloat = PanelSlideView.shadowReach
    /// Transparent band on each side that the shadow draws into when the
    /// panel is narrower than the screen. A full width panel runs past the
    /// screen edges, so its sides need none.
    private var sideInset: CGFloat { PanelWidth.isFull ? 0 : shadowInset }

    // MARK: - Screen Selection

    /// Returns the screen that contains `point`, if any.
    ///
    /// Kept static and dependency free so the multi display placement rules can
    /// be exercised without attaching real hardware.
    static func screen(containing point: NSPoint, in screens: [NSScreen]) -> NSScreen? {
        screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    /// The display the user is actually working on.
    ///
    /// `NSScreen.main` resolves to the screen owning the key window, not the
    /// screen the user is looking at. Popback is a menu bar app and is never
    /// the active app when the hotkey fires, so `NSScreen.main` can point at
    /// whichever display last held focus and the panel slides in on the wrong
    /// screen. The pointer location matches the user's intent, so prefer it and
    /// fall back to `NSScreen.main` only when the pointer is off screen.
    ///
    /// Settings > Appearance > Show Panel On can instead pick the display with
    /// the frontmost app's window or the main display.
    private var activeScreen: NSScreen {
        let screens = NSScreen.screens
        // The display chosen by the setting; nil falls back to the pointer's.
        let preferred: NSScreen? = switch PanelScreen.current {
        case .pointer: nil
        case .activeWindow: Self.frontWindowScreen(in: screens)
        // The first screen is the one with the menu bar.
        case .main: screens.first
        }
        return preferred
            ?? Self.screen(containing: NSEvent.mouseLocation, in: screens)
            ?? NSScreen.main
            ?? screens.first!
    }

    /// The display holding most of the frontmost app's front window, if any.
    ///
    /// Window bounds are readable without Screen Recording permission; only
    /// titles are not. Popback never owns the front window when the hotkey
    /// fires, so the frontmost app is the one the user was working in.
    /// - Parameter screens: The connected displays, menu bar display first.
    private static func frontWindowScreen(in screens: [NSScreen]) -> NSScreen? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let primary = screens.first,
              let windows = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
              ) as? [[String: Any]] else { return nil }

        // The list runs front to back, so the first normal window of the app
        // is its front window.
        let front = windows.first { info in
            (info[kCGWindowOwnerPID as String] as? pid_t) == pid
                && (info[kCGWindowLayer as String] as? Int) == 0
        }
        guard let boundsInfo = front?[kCGWindowBounds as String] as? NSDictionary,
              let cgBounds = CGRect(dictionaryRepresentation: boundsInfo) else { return nil }

        // Window bounds have their origin at the top left of the main display;
        // AppKit screen frames have theirs at its bottom left.
        let bounds = NSRect(
            x: cgBounds.minX,
            y: primary.frame.maxY - cgBounds.maxY,
            width: cgBounds.width,
            height: cgBounds.height
        )
        return screens.max { lhs, rhs in
            let lhsArea = lhs.frame.intersection(bounds)
            let rhsArea = rhs.frame.intersection(bounds)
            return lhsArea.width * lhsArea.height < rhsArea.width * rhsArea.height
        }.flatMap { $0.frame.intersects(bounds) ? $0 : nil }
    }

    /// Builds the panel and renders its first frame off screen so the first
    /// hotkey press only has to animate. Called shortly after launch.
    func prewarm(modelContainer: ModelContainer, appState: AppState) {
        guard panel == nil else { return }
        self.appState = appState

        // Build the warm panel at its real on screen position. Parking it below
        // the screen would hand it to a display stacked underneath before the
        // first hotkey press ever happens. It stays invisible via `alphaValue`.
        let screenFrame = activeScreen.visibleFrame
        let frame = panelFrame(in: screenFrame, y: screenFrame.origin.y)
        let inset = sideInset

        let warm = PopbackPanel(contentRect: frame)
        warm.alphaValue = 0
        warm.contentView = makeContentView(modelContainer: modelContainer, appState: appState, size: frame.size)
        contentContainer?.sideInset = inset
        refitContent()
        warm.orderFrontRegardless()
        warm.contentView?.layoutSubtreeIfNeeded()
        warm.displayIfNeeded()
        warm.orderOut(nil)
        warm.alphaValue = 1
        panel = warm
    }

    /// Presents the existing history window on the requested display.
    /// - Parameters:
    ///   - modelContainer: The store supplying history when the window is first built.
    ///   - appState: The application state used by the panel content.
    ///   - toggleIfVisible: Closes the panel if it is already shown on the target display.
    func present(modelContainer: ModelContainer, appState: AppState, toggleIfVisible: Bool) {
        if isHiding {
            // An explicit Open during dismissal always asks to see history again.
            reopenAfterHiding = toggleIfVisible ? !reopenAfterHiding : true
            return
        }

        // Resolve the destination once for both the toggle decision and placement.
        let screen = activeScreen
        if toggleIfVisible, isVisible, let panel,
           panel.screen == screen, panel.isListedOnActiveSpace {
            hidePanel()
            return
        }

        if quickLookPanel != nil { hideQuickLook() }
        anchorKeyboard()
        self.appState = appState

        // Use the portion of the chosen display available above the Dock.
        let screenFrame = screen.visibleFrame
        // The window stays at this frame while its content animates.
        let endFrame = panelFrame(in: screenFrame, y: screenFrame.origin.y)
        // Read once so the frame and the content agree on the side bands.
        let inset = sideInset

        if panel == nil {
            panel = PopbackPanel(contentRect: endFrame)
            panel?.contentView = makeContentView(
                modelContainer: modelContainer,
                appState: appState,
                size: endFrame.size
            )
        } else {
            panel?.setFrame(endFrame, display: false)
        }
        contentContainer?.sideInset = inset
        refitContent()

        // The panel frame stays put; the content starts one panel height below
        // the window and rides up into it. Moving the window itself would push
        // it onto a display stacked underneath, which is how the panel used to
        // end up on the wrong screen.
        let animates = !isVisible && Self.animatesPanel
        if !isVisible {
            contentHost?.frame.origin.y = animates ? -endFrame.height : 0
        }
        panel?.alphaValue = 1

        panel?.orderFrontRegardless()
        panel?.makeKey()
        verifyPresentation()
        // A move or repeated Open keeps the search field, observers and event monitors.
        guard !isVisible else { return }
        panel?.makeFirstResponder(nil)

        // Mark visible and consume any pending leading-edge scroll reset BEFORE laying out and flushing
        // the parked first frame, so the shelf is already at `x = 0` before sliding onto the screen.
        isVisible = true
        appState.preparePanelForPresentation()

        // Ordering a window in is not instant: the window server needs a
        // composited frame before anything reaches the screen. Starting the
        // slide in this same turn meant the easeOut curve was already most of
        // the way through by the time the panel actually appeared, so the
        // content popped in instead of riding up. Push the parked first frame
        // out now, then start the slide on the next main actor turn so the
        // whole curve happens on screen. `hidePanel` never had this problem
        // because its window is already visible when it animates.
        panel?.contentView?.layoutSubtreeIfNeeded()
        panel?.contentView?.displayIfNeeded()
        CATransaction.flush()

        if animates {
            slideContentIn()
        }

        observeMenuTracking()
        installClickMonitor()
        installMouseMonitor()
        installScrollMonitor()
        installKeyMonitor()
        installLayoutSettingsObserver()
    }

    /// Checks the window once after ordering. Repeated requests share the pending check.
    private func verifyPresentation() {
        guard presentationCheck == nil, let window = panel else { return }
        presentationCheck = Task { @MainActor [weak self, weak window] in
            do { try await Task.sleep(for: Self.presentationSettleDelay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.presentationCheck = nil
            guard let window, self.panel === window, self.isVisible, !self.isHiding,
                  !NSApp.isHidden, let replacement = window.replaceIfMissingFromActiveSpace() else { return }
            self.panel = replacement
            replacement.makeKey()
        }
    }

    private func slideContentIn() {
        Task { @MainActor [weak self] in
            guard let self, self.isVisible, !self.isHiding, let contentHost = self.contentHost else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.25
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                // Only the origin moves. Animating the whole frame would also
                // carry a width captured before any resize that lands mid-slide.
                contentHost.animator().setFrameOrigin(
                    NSPoint(x: self.contentContainer?.sideInset ?? 0, y: 0)
                )
            })
        }
    }

    /// Sizes the content to the panel from the window's own frame, not from
    /// whatever size the container ended up with. A report on macOS 26.7 (#38)
    /// showed a correctly sized, centered panel whose content was narrower
    /// from the first time it opened; this covers the case where the
    /// container itself did not follow the window.
    private func refitContent() {
        guard let panel, let container = contentContainer else { return }
        let size = panel.contentRect(forFrameRect: panel.frame).size
        if container.frame.size != size {
            container.frame = NSRect(origin: .zero, size: size)
        }
        container.fitHostedViewWidth()
    }

    func restoreKeyboardNavigationFocus(activateApp: Bool = false) {
        guard isVisible, !isHiding, let panel else { return }
        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
    }

    /// Hides the panel and finishes any pending work once it is off screen.
    /// - Parameter completion: Runs after the panel has left the screen.
    func hidePanel(then completion: (@MainActor @Sendable () -> Void)? = nil) {
        guard isVisible, let panel else { return }
        if let completion { hideCompletions.append(completion) }
        // A new explicit hide takes precedence over a pending hotkey reopen.
        reopenAfterHiding = false
        guard !isHiding else { return }
        isHiding = true
        presentationCheck?.cancel()
        presentationCheck = nil
        stopMenuTracking()
        panel.makeFirstResponder(nil)
        onPanelWillHide?()
        hideQuickLook()
        dismissChildPopovers()
        /// Source application being reactivated if Quick Look or an editor popover temporarily activated Popback.
        let restoredApp = restoreAppAfterQuickLookIfNeeded()

        let panelHeight = panel.frame.height

        removeClickMonitor()
        removeMouseMonitor()
        removeScrollMonitor()
        removeKeyMonitor()
        removeLayoutSettingsObserver()

        let finish: @MainActor () -> Void = { [weak self] in
            panel.orderOut(nil)
            self?.contentHost?.frame.origin.y = 0
            self?.isVisible = false
            // Ensure WindowServer finishes switching focus back to the source app before Direct Paste `⌘V` fires.
            if let restoredApp,
               self?.hideCompletions.isEmpty == false,
               NSWorkspace.shared.frontmostApplication?.processIdentifier != restoredApp.processIdentifier {
                Task { @MainActor [weak self] in
                    await Self.waitForFrontmostApplication(restoredApp)
                    self?.finishHiding()
                }
                return
            }
            self?.finishHiding()
        }

        guard Self.animatesPanel else {
            finish()
            return
        }

        NSAnimationContext.runAnimationGroup({ [contentHost] context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            contentHost?.animator().setFrameOrigin(
                NSPoint(x: contentHost?.frame.minX ?? 0, y: -panelHeight)
            )
        }, completionHandler: {
            Task { @MainActor in
                finish()
            }
        })
    }

    /// Drains close callbacks once and honors shortcut presses made during the slide.
    private func finishHiding() {
        isHiding = false
        /// Snapshot both values before callbacks can open the panel again.
        let completions = hideCompletions
        /// Opening explicitly or toggling during the slide can request a reopen.
        let shouldReopen = reopenAfterHiding
        hideCompletions.removeAll()
        reopenAfterHiding = false
        for completion in completions { completion() }
        if shouldReopen, !isVisible { appState?.openPanel() }
    }

    /// Tracks AppKit's synchronous menu notifications while the panel is visible.
    private func observeMenuTracking() {
        /// AppKit posts both tracking notifications on the main thread.
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(menuDidBeginTracking(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(menuDidEndTracking(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
    }

    /// Records a menu that may need to be dismissed along with the panel.
    /// - Parameter note: The AppKit notification containing the tracking menu.
    @objc private func menuDidBeginTracking(_ note: Notification) {
        if let menu = note.object as? NSMenu { trackingMenus.add(menu) }
    }

    /// Removes a menu that AppKit has already dismissed.
    /// - Parameter note: The AppKit notification containing the finished menu.
    @objc private func menuDidEndTracking(_ note: Notification) {
        if let menu = note.object as? NSMenu { trackingMenus.remove(menu) }
    }

    /// Dismisses active menus so the next global shortcut can be delivered immediately.
    private func stopMenuTracking() {
        /// Stop observing before cancelling, since cancellation can post more notifications.
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSMenu.didBeginTrackingNotification, object: nil)
        center.removeObserver(self, name: NSMenu.didEndTrackingNotification, object: nil)
        for menu in trackingMenus.allObjects { menu.cancelTrackingWithoutAnimation() }
        trackingMenus.removeAllObjects()
    }

    // MARK: - Layout Settings (resize the open panel)

    /// Only installed while the panel is open; a closed panel picks the
    /// settings up the next time it opens.
    private func installLayoutSettingsObserver() {
        guard layoutSettingsObserver == nil else { return }
        layoutSettingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyLayoutSettings()
            }
        }
    }

    private func removeLayoutSettingsObserver() {
        if let observer = layoutSettingsObserver {
            NotificationCenter.default.removeObserver(observer)
            layoutSettingsObserver = nil
        }
    }

    /// Resizes the open panel to the current width and card size settings.
    /// It stays on the screen it is on: the pointer is likely over the
    /// Settings window, which may be on another display.
    private func applyLayoutSettings() {
        guard isVisible, let panel, let screen = panel.screen else { return }
        // Any setting posts the notification; skip the ones that leave the
        // panel as it is.
        let screenFrame = screen.visibleFrame
        let frame = panelFrame(in: screenFrame, y: screenFrame.origin.y)
        let inset = sideInset
        guard frame != panel.frame || inset != contentContainer?.sideInset else { return }

        panel.setFrame(frame, display: true)
        contentContainer?.sideInset = inset
        refitContent()
        if let quickLookPanel, let quickLookSession, let visibleFrame = visiblePanelFrame {
            quickLookPanel.setFrame(screenFrame, display: true)
            quickLookSession.updateGeometry(screenFrame: screenFrame, visiblePanelFrame: visibleFrame)
        }
    }

    // MARK: - Click Monitor (dismiss on outside click)

    /// Whether the panel currently has an open pinboard editor or visible child popover window.
    private var hasPresentedChildPopover: Bool {
        if appState?.isPinboardEditorPresented == true { return true }
        return panel?.childWindows?.contains(where: \.isVisible) == true
    }

    /// Checks whether a screen point lands inside the visible history panel or any visible child popover window.
    /// - Parameter screenPoint: Mouse position in global screen coordinates.
    /// - Returns: `true` if the point lies inside the panel or an active child window.
    private func containsInPanelOrChildWindows(_ screenPoint: NSPoint) -> Bool {
        if let visibleFrame = visiblePanelFrame, visibleFrame.contains(screenPoint) {
            return true
        }
        return panel?.childWindows?.contains { $0.isVisible && $0.frame.contains(screenPoint) } == true
    }

    /// Closes any visible child popover windows so they never float orphaned while the panel hides.
    private func dismissChildPopovers() {
        /// Snapshot of child windows currently attached to the history panel.
        let children = panel?.childWindows ?? []
        for child in children where child.isVisible {
            child.orderOut(nil)
        }
    }

    /// Prepares the non-activating history panel for a SwiftUI popover containing editable controls:
    /// closes Quick Look if active, marks editor state, and temporarily activates Popback so the
    /// popover's text field receives reliable keyboard and IME focus.
    func beginPinboardEditorPresentation() {
        if quickLookPanel != nil { hideQuickLook() }
        appState?.isPinboardEditorPresented = true
        activateAppTemporarilyIfNeeded()
    }

    /// Restores keyboard focus to the history shelf after the pinboard editor popover closes.
    func endPinboardEditorPresentation() {
        appState?.isPinboardEditorPresented = false
        guard isVisible, !isHiding, let panel else { return }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
    }

    private func installClickMonitor() {
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp]
        ) { [weak self] event in
            Task { @MainActor in
                guard let self, self.isVisible else { return }
                if event.type == .leftMouseUp, self.appState?.draggedClipboardItemID != nil {
                    self.appState?.finishClipboardDrag()
                    return
                }
                if self.visiblePanelFrame != nil,
                   !self.containsInPanelOrChildWindows(NSEvent.mouseLocation) {
                    self.hidePanel()
                }
            }
        }
    }

    private func removeClickMonitor() {
        if let monitor = clickMonitor {
            NSEvent.removeMonitor(monitor)
            clickMonitor = nil
        }
    }

    // MARK: - Mouse Monitor (release search focus before card clicks)

    private func installMouseMonitor() {
        mouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp]
        ) { [weak self] event in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                if event.type == .leftMouseUp, self.appState?.draggedClipboardItemID != nil {
                    self.appState?.finishClipboardDrag()
                } else if event.type == .leftMouseDown || event.type == .rightMouseDown,
                          event.window === self.panel,
                          let visibleFrame = self.visiblePanelFrame,
                          !visibleFrame.contains(NSEvent.mouseLocation) {
                    // Let an open popover absorb the first outside click rather than closing the whole panel.
                    if !self.hasPresentedChildPopover {
                        // A click on the shadow band above the panel still lands
                        // on the panel's window. It is outside what people see as
                        // the panel, so treat it like any other outside click.
                        self.hidePanel()
                    }
                } else {
                    self.releaseTextFocusIfNeeded(for: event)
                }
            }
            return event
        }
    }

    private func removeMouseMonitor() {
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
    }

    // MARK: - Scroll Monitor (mouse wheel over the sideways card rows)

    /// Synthesized trackpad zoom gestures intercepted while Quick Look is visible.
    private static let quickLookZoomGestureMask: NSEvent.EventTypeMask = [.magnify, .smartMagnify]

    private func installScrollMonitor() {
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            /// Whether the sideways card row translated and consumed this wheel event.
            let handled: Bool = MainActor.assumeIsolated { [weak self] in
                self?.translateWheelToHorizontalScroll(event) ?? false
            }
            return handled ? nil : event
        }
    }

    private func removeScrollMonitor() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }

    /// Installs a local trackpad zoom monitor scoped strictly to the Quick Look popover lifetime.
    private func installQuickLookGestureMonitor() {
        guard quickLookGestureMonitor == nil else { return }
        quickLookGestureMonitor = NSEvent.addLocalMonitorForEvents(
            matching: Self.quickLookZoomGestureMask
        ) { event in
            /// Whether the active Quick Look image zoom controller consumed this gesture.
            let handled: Bool = MainActor.assumeIsolated { [weak self] in
                self?.handleQuickLookGesture(event) ?? false
            }
            return handled ? nil : event
        }
    }

    /// Tears down the Quick Look trackpad zoom monitor as soon as the popover closes.
    private func removeQuickLookGestureMonitor() {
        if let monitor = quickLookGestureMonitor {
            NSEvent.removeMonitor(monitor)
            quickLookGestureMonitor = nil
        }
    }

    /// Routes trackpad pinch and two-finger double-tap gestures directly to the active Quick Look image
    /// controller so zooming works even when the cursor rests on the card shelf after pressing Space,
    /// while leaving gestures untouched for non-image previews (such as `PDFView`).
    /// - Parameter event: Trackpad `.magnify` or `.smartMagnify` event.
    /// - Returns: `true` when consumed by the active Quick Look image zoom controller.
    private func handleQuickLookGesture(_ event: NSEvent) -> Bool {
        guard isVisible,
              let quickLookPanel,
              let session = quickLookSession,
              session.supportsZoom else { return false }

        // Ignore gestures targeting unrelated Popback windows (such as Settings).
        if let eventWindow = event.window,
           eventWindow !== quickLookPanel,
           eventWindow !== panel {
            return false
        }

        switch event.type {
        case .magnify:
            return session.zoom.handleMagnify(event, in: quickLookPanel)
        case .smartMagnify:
            return session.zoom.handleSmartMagnify(event, in: quickLookPanel)
        default:
            return false
        }
    }

    /// Re-sends a mouse wheel as horizontal movement over a sideways card row.
    private func translateWheelToHorizontalScroll(_ event: NSEvent) -> Bool {
        guard isVisible,
              let window = event.window,
              window === panel || window === quickLookPanel,
              let scrollView = horizontalScrollView(under: event, in: window) else { return false }

        // Quick Look images own all mouse wheel and trackpad scroll events directly (zoom or pan).
        if scrollView is ZoomingImageScrollView {
            return false
        }

        let clip = scrollView.contentView.bounds.size
        let document = scrollView.documentView?.frame.size ?? .zero
        let input = WheelScrollTranslation.Input(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            phase: WheelScrollTranslation.phase(of: event),
            canScrollHorizontally: document.width - clip.width > 0.5,
            canScrollVertically: document.height - clip.height > 0.5
        )
        guard wheelTranslator.shouldTranslate(input) else { return false }

        guard let horizontalEvent = WheelScrollTranslation.horizontalCopy(of: event) else { return false }
        scrollView.scrollWheel(with: horizontalEvent)
        return true
    }

    private func horizontalScrollView(under event: NSEvent, in window: NSWindow) -> NSScrollView? {
        guard let contentView = window.contentView else { return nil }
        // `NSView.hitTest(_:)` expects coordinates in `contentView.superview`'s space, not `contentView`'s
        // own space (important when `contentView` is a flipped `NSHostingView`).
        let point = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hit = contentView.hitTest(point) else { return nil }

        var view: NSView? = hit
        while let current = view {
            if let scrollView = current as? NSScrollView {
                return scrollView
            }
            view = current.superview
        }
        return nil
    }

    private func releaseTextFocusIfNeeded(for event: NSEvent) {
        guard isVisible, let panel, event.window === panel else { return }

        let screenPoint = NSEvent.mouseLocation
        guard visiblePanelFrame?.contains(screenPoint) == true else { return }

        if isTextInputFocused(in: panel),
           !eventHitsTextInput(event, in: panel) {
            panel.makeFirstResponder(nil)
        }
    }

    private func isTextInputFocused(in panel: NSPanel) -> Bool {
        guard let firstResponder = panel.firstResponder else { return false }
        return firstResponder is NSTextView || firstResponder is NSTextField
    }

    private func eventHitsTextInput(_ event: NSEvent, in panel: NSPanel) -> Bool {
        guard let contentView = panel.contentView else { return false }
        /// Convert into `contentView.superview`'s coordinate space as required by `NSView.hitTest(_:)`.
        let locationInSuperview = contentView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        guard let hitView = contentView.hitTest(locationInSuperview) else { return false }

        var view: NSView? = hitView
        while let current = view {
            if current is NSTextField || current is NSTextView {
                return true
            }
            view = current.superview
        }
        return false
    }

    /// Shared by mouse tabs and Cmd+number. Clear the old navigation cache
    /// synchronously so a fast Return cannot paste an item from the old tab
    /// while SwiftUI is still rendering the new one.
    func selectTab(_ tab: PanelTab) {
        guard let appState, isVisible, appState.selectedTab != tab else { return }
        // The cards leave without reporting that the pointer left them.
        appState.hoveredClipID = nil
        anchorKeyboard()
        if quickLookPanel != nil { hideQuickLook() }
        appState.selectForPreview(nil)
        appState.searchState.selectedIndex = nil
        appState.currentFilteredItems = []
        appState.selectedTab = tab
    }

    // MARK: - Key Monitor (tab shortcuts, arrow keys, space, esc, return)

    private func installKeyMonitor() {
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            let commandOnly = event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.commandHeldChanged(self.hasPresentedChildPopover ? false : commandOnly)
            }
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let eventWindowNumber = event.windowNumber
            let handled: Bool = MainActor.assumeIsolated { [weak self] in
                guard let self, self.isVisible else { return false }
                // A ⌘ chord like ⌘Z or ⌘V is under way; don't flash the hints.
                self.tabHintTask?.cancel()

                // Pass through key events that target other windows (e.g. the rename
                // alert), so their text fields receive Return/Escape as expected.
                if eventWindowNumber != 0,
                   eventWindowNumber != self.panel?.windowNumber,
                   eventWindowNumber != self.quickLookPanel?.windowNumber {
                    return false
                }

                // Never navigate behind a create/rename/delete sheet, modal, or child popover.
                guard self.panel?.attachedSheet == nil,
                      self.quickLookPanel?.attachedSheet == nil,
                      NSApp.modalWindow == nil,
                      !self.hasPresentedChildPopover else { return false }

                // While a clip is edited in the preview the keys belong to the
                // editor. Esc cancels (unless an input method is composing);
                // ⌘S reaches the view's Save button (#54).
                if self.appState?.editingClipID != nil, self.quickLookPanel != nil {
                    let composing = (self.quickLookPanel?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
                    if keyCode == 53, !composing {
                        self.appState?.cancelEdit()
                        return true
                    }
                    return false
                }
                let isCommandOnly = event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command

                // Handle tab shortcuts before the search-field pass-through.
                // Missing tabs are a no-op, not a shortcut for the frontmost app.
                if let index = PanelTabShortcut.index(keyCode: keyCode, modifiers: event.modifierFlags) {
                    if let appState = self.appState,
                       let tab = PanelTabShortcut.target(at: index, pinboardIDs: appState.orderedPinboardIDs) {
                        self.selectTab(tab)
                    }
                    return true
                }

                // ⌘, opens Settings, also from the search field (#25).
                if keyCode == 43,
                   event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
                    self.appState?.openSettings()
                    return true
                }

                if self.quickLookPanel != nil {
                    if isCommandOnly, keyCode == 14, let session = self.quickLookSession, AppState.canEdit(session.item) { // ⌘E
                        session.editingDraft = session.item.textContent ?? ""
                        self.appState?.editingClipID = session.item.id
                        return true
                    }
                    if let session = self.quickLookSession,
                       session.supportsZoom,
                       let action = ImageZoomController.action(keyCode: keyCode, modifiers: event.modifierFlags) {
                        session.zoom.perform(action)
                        return true
                    }
                    return self.processKey(keyCode)
                }

                // Check if a text field is focused (search bar) - let it handle the event
                if let firstResponder = self.panel?.firstResponder,
                   firstResponder is NSTextView || firstResponder is NSTextField {
                    // Still handle Escape to close search/panel
                    if keyCode == 53 {
                        return self.processKey(keyCode)
                    }
                    // Results sit in a sideways row, so while typing a search
                    // ←/→ move between them and Return pastes the selected one.
                    // Left to the field: modified keys (text selection), an
                    // input method still composing (Korean), and read-only
                    // text such as a preview's selectable text.
                    let textView = firstResponder as? NSTextView
                    let isEditing = textView?.isEditable ?? true
                    let isComposing = textView?.hasMarkedText() ?? false
                    let isPlain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
                    if isEditing, !isComposing, isPlain, keyCode == 123 || keyCode == 124 || keyCode == 36 {
                        return self.processKey(keyCode)
                    }
                    // Tab leaves the search for the results, which stay filtered,
                    // so Space previews and the arrows move as usual. Typing a
                    // character or Tab goes back to the field.
                    if isEditing, !isComposing, keyCode == 48,
                       event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                        self.focusResults()
                        return true
                    }
                    return false
                }

                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                if modifiers == .command, keyCode == 6 { // ⌘Z
                    return self.appState?.undoDeletion() ?? false
                }
                if modifiers.isEmpty, keyCode == 51 || keyCode == 117 { // Delete, Forward Delete
                    return self.deleteSelectedClip()
                }
                if modifiers == .command, keyCode == 14 { // ⌘E
                    return self.editTargetClip()
                }

                if keyCode == 48, !modifiers.contains(.command), !modifiers.contains(.option),
                   !modifiers.contains(.control), self.focusSearchField() {
                    return true
                }
                if self.startSearch(with: event) {
                    return true
                }

                return self.processKey(keyCode)
            }
            return handled ? nil : event
        }
    }

    /// Keys that keep their panel meaning instead of starting a search: Return, Tab,
    /// Space, Delete, Escape, Forward Delete, the arrows, and keypad Enter.
    private static let navigationKeyCodes: Set<UInt16> = [36, 48, 49, 51, 53, 117, 123, 124, 125, 126, 76]

    /// Typing a character with the panel open moves to the search field and types it
    /// there, so a search needs no click or Tab first (#74).
    private func startSearch(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              !Self.navigationKeyCodes.contains(event.keyCode),
              event.keyCode != QuickLookKeySetting.keyCode,
              let characters = event.characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ scalar in
                  // Function keys arrive as private-use characters.
                  !CharacterSet.controlCharacters.contains(scalar) && !(0xF700...0xF8FF).contains(scalar.value)
              }),
              focusSearchField() else { return false }
        // Focusing a field selects its text; keep what is there and type after it.
        if let panel, let editor = Self.searchField(in: panel.contentView)?.currentEditor() {
            editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
        }
        // Deliver the key again on the next pass, once the field has focus, so it
        // takes the same path as typing into the field (input method included).
        NSApp.postEvent(event, atStart: true)
        return true
    }

    @discardableResult
    private func focusSearchField() -> Bool {
        guard let panel, let field = Self.searchField(in: panel.contentView) else { return false }
        return panel.makeFirstResponder(field)
    }

    /// Moves the keyboard from the search field to the results, keeping the search.
    private func focusResults() {
        guard let panel, let appState else { return }
        panel.makeFirstResponder(nil)
        if appState.searchState.selectedIndex == nil, !appState.currentFilteredItems.isEmpty {
            appState.searchState.selectedIndex = 0
        }
    }

    private static func searchField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.isEditable, !field.isHidden {
            return field
        }
        for subview in view.subviews {
            if let field = searchField(in: subview) { return field }
        }
        return nil
    }

    private func anchorKeyboard() {
        keyboardAnchor = NSEvent.mouseLocation
    }

    /// The card under the pointer, if the pointer has moved since the
    /// keyboard last took over (#26).
    private func pointedCardIndex(in items: [ClipboardItem]) -> Int? {
        guard let appState, let hovered = appState.hoveredClipID,
              NSEvent.mouseLocation != keyboardAnchor else { return nil }
        return items.firstIndex { $0.id == hovered }
    }

    /// Opens the preview with the clip's text in an editor (#54).
    func beginEditing(_ item: ClipboardItem) {
        guard let appState, AppState.canEdit(item) else { return }
        if let idx = appState.currentFilteredItems.firstIndex(where: { $0.id == item.id }) {
            appState.searchState.selectedIndex = idx
        }
        showQuickLook(item: item)
        appState.editingClipID = item.id
    }

    /// ⌘E edits the card under the pointer, like Space previews it, or
    /// else the selected card.
    private func editTargetClip() -> Bool {
        guard let appState, appState.previewItem == nil else { return false }
        let items = appState.currentFilteredItems
        guard let idx = pointedCardIndex(in: items) ?? appState.searchState.selectedIndex,
              idx < items.count else { return false }
        guard AppState.canEdit(items[idx]) else {
            // Say why nothing opened instead of ignoring the key.
            appState.showToast(String(localized: "Only plain text clips can be edited."), systemImage: "pencil.slash")
            return true
        }
        beginEditing(items[idx])
        return true
    }

    /// Deletes the selected card from history, or on a pinboard tab removes
    /// it from that pinboard only. ⌘Z restores it (#45).
    private func deleteSelectedClip() -> Bool {
        guard let appState, appState.previewItem == nil,
              let idx = appState.searchState.selectedIndex,
              idx < appState.currentFilteredItems.count else { return false }
        /// Currently selected clipboard item targeted for deletion.
        let item = appState.currentFilteredItems[idx]
        // Ignore stale references if `@Query` has not replaced a previously deleted record yet.
        guard !item.isDeleted, item.modelContext != nil else { return false }
        switch appState.selectedTab {
        case .history:
            appState.deleteClip(item)
        case .pinboard(let pinboardID):
            /// Clip identifier used to locate its membership entry on the active pinboard.
            let itemID = item.id
            guard let entry = item.modelContext.flatMap({ context in
                try? context.fetch(FetchDescriptor<PinboardEntry>(
                    predicate: #Predicate { $0.clipboardItem?.id == itemID && $0.pinboard?.id == pinboardID }
                )).first
            }) else { return false }
            appState.removeFromPinboard(entry)
        }
        return true
    }

    private func processKey(_ keyCode: UInt16) -> Bool {
        guard let appState, isVisible else { return false }
        let items = appState.currentFilteredItems
        let maxIndex = items.count - 1

        // Quick Look toggle (user-configurable key, default Space)
        if keyCode == QuickLookKeySetting.keyCode {
            if quickLookPanel != nil {
                hideQuickLook()
                return true
            }
            if appState.previewItem != nil {
                withAnimation(.easeOut(duration: 0.2)) {
                    appState.selectForPreview(nil)
                }
                return true
            }
            // The card under the pointer wins over the keyboard selection,
            // and becomes the selection so arrows continue from it (#26).
            if let idx = pointedCardIndex(in: items) {
                appState.searchState.selectedIndex = idx
                showQuickLook(item: items[idx])
                return true
            }
            if let idx = appState.searchState.selectedIndex, idx < items.count {
                let item = items[idx]
                showQuickLook(item: item)
                return true
            }
            return false
        }

        switch keyCode {
        case 53: // Escape
            if quickLookPanel != nil {
                hideQuickLook()
                return true
            }
            if appState.previewItem != nil {
                appState.searchState.selectedIndex = nil
                appState.selectForPreview(nil)
                return true
            }
            if appState.searchState.isActive {
                appState.searchState.reset()
                return true
            }
            if appState.selectedTab != .history {
                selectTab(.history)
                return true
            }
            appState.hidePanel()
            return true

        case 123: // Left arrow
            anchorKeyboard()
            appState.searchState.moveSelection(by: -1, maxIndex: maxIndex)
            if let idx = appState.searchState.selectedIndex, idx < items.count {
                if quickLookPanel != nil {
                    updateQuickLook(for: items[idx])
                } else if appState.previewItem != nil {
                    appState.previewItem = items[idx]
                }
            }
            return true

        case 124: // Right arrow
            anchorKeyboard()
            appState.searchState.moveSelection(by: 1, maxIndex: maxIndex)
            if let idx = appState.searchState.selectedIndex, idx < items.count {
                if quickLookPanel != nil {
                    updateQuickLook(for: items[idx])
                } else if appState.previewItem != nil {
                    appState.previewItem = items[idx]
                }
            }
            return true

        case 125: // Down arrow - next file in File Group Quick Look
            if let session = quickLookSession, session.isFileGroup {
                session.selectNextFile()
                return true
            }
            return false

        case 126: // Up arrow - previous file in File Group Quick Look
            if let session = quickLookSession, session.isFileGroup {
                session.selectPreviousFile()
                return true
            }
            return false

        case 36: // Return - paste
            if let item = quickLookSession?.item {
                appState.paste(item)
                return true
            }

            guard let idx = appState.searchState.selectedIndex,
                  idx < items.count else { return false }
            appState.paste(items[idx])
            return true

        default:
            return false
        }
    }

    // MARK: - Clipboard Quick Look

    /// Presents or updates the card-anchored Quick Look popover for `item`.
    /// - Parameter item: Clipboard item to preview.
    private func showQuickLook(item: ClipboardItem) {
        guard let appState else { return }

        appState.selectForPreview(nil)

        /// Active screen hosting the history panel and Quick Look overlay.
        let screen = self.panel?.screen ?? activeScreen
        /// Usable screen bounds covered by the transparent Quick Look overlay window.
        let screenFrame = screen.visibleFrame
        /// Visible history panel frame (excluding shadow bands) used to align card anchors.
        let resolvedPanelFrame = visiblePanelFrame ?? NSRect(
            x: screenFrame.minX,
            y: screenFrame.minY,
            width: screenFrame.width,
            height: baseHeight
        )

        if let existingPanel = quickLookPanel, let existingSession = quickLookSession {
            existingPanel.setFrame(screenFrame, display: false)
            existingSession.update(
                item: item,
                screenFrame: screenFrame,
                visiblePanelFrame: resolvedPanelFrame
            )
            existingPanel.orderFrontRegardless()
            activateAppForQuickLookIfNeeded(targetPanel: existingPanel)
            installQuickLookGestureMonitor()
            return
        }

        /// Persistent session reused as the user switches cards or files inside Quick Look.
        let session = QuickLookSession(
            item: item,
            screenFrame: screenFrame,
            visiblePanelFrame: resolvedPanelFrame
        )
        quickLookSession = session

        /// Transparent floating panel hosting the anchored popover and spotlight scrim.
        let overlayPanel = ClipboardQuickLookPanel(contentRect: screenFrame)
        quickLookPanel = overlayPanel

        overlayPanel.contentView = NSHostingView(
            rootView: ClipboardQuickLookView(
                session: session,
                onClose: { [weak self] in
                    self?.hideQuickLook()
                },
                onPaste: { [weak appState] selectedItem in
                    appState?.paste(selectedItem)
                },
                onSelectItem: { [weak self] selectedItem in
                    self?.selectQuickLookItem(selectedItem)
                }
            )
            .environment(appState)
            .tint(DesignTokens.Brand.adaptiveAccent)
        )

        overlayPanel.orderFrontRegardless()
        activateAppForQuickLookIfNeeded(targetPanel: overlayPanel)
        installQuickLookGestureMonitor()
    }

    /// Discards any saved source application before opening Popback's own Settings or System Settings.
    func discardQuickLookPreviousApp() {
        appActivatedForQuickLook = false
        quickLookPreviousApp = nil
    }

    /// Activates Popback in WindowServer while Quick Look or an editor popover is visible so
    /// macOS delivers trackpad gestures and full popover text/IME focus. Uses
    /// `NSRunningApplication.current.isActive` because `NSApp.isActive` can report `true` for
    /// an accessory app even while another app owns WindowServer focus.
    private func activateAppTemporarilyIfNeeded() {
        if !NSRunningApplication.current.isActive {
            /// Currently frontmost source application to restore when the panel hides or pastes.
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                quickLookPreviousApp = frontmost
            }
            appActivatedForQuickLook = true
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    /// Activates Popback in WindowServer and makes the Quick Look overlay panel key.
    /// - Parameter targetPanel: Quick Look overlay panel being presented or updated.
    private func activateAppForQuickLookIfNeeded(targetPanel: ClipboardQuickLookPanel) {
        activateAppTemporarilyIfNeeded()
        targetPanel.makeKeyAndOrderFront(nil)
    }

    /// Restores focus to the source application if Quick Look temporarily activated Popback and
    /// Popback is still the active process in WindowServer.
    /// - Returns: The application asked to reactivate, or `nil` when no handoff was needed.
    private func restoreAppAfterQuickLookIfNeeded() -> NSRunningApplication? {
        guard appActivatedForQuickLook else {
            quickLookPreviousApp = nil
            return nil
        }
        appActivatedForQuickLook = false
        /// Source application recorded before Quick Look activated Popback.
        let previous = quickLookPreviousApp
        quickLookPreviousApp = nil

        // Do not pull focus back if the user already switched to another app (e.g., Reveal in Finder / Open).
        guard NSRunningApplication.current.isActive else { return nil }
        if let previous, !previous.isTerminated {
            NSApp.yieldActivation(to: previous)
            previous.activate()
            return previous
        }
        NSApp.deactivate()
        return nil
    }

    /// Waits briefly until `targetApp` becomes frontmost (capped at ~150 ms) so Direct Paste `⌘V`
    /// always lands in the source app even when panel slide animations are disabled.
    /// - Parameter targetApp: Source application that was just asked to reactivate.
    private static func waitForFrontmostApplication(_ targetApp: NSRunningApplication) async {
        /// Process identifier of the source application expected to regain frontmost status.
        let targetPID = targetApp.processIdentifier
        for _ in 0..<10 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID {
                return
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    /// Switches Quick Look and the shelf selection to `item` (e.g., when clicking another card while previewing).
    /// - Parameter item: Target clipboard item from the active tab.
    private func selectQuickLookItem(_ item: ClipboardItem) {
        guard let appState else { return }
        if let idx = appState.currentFilteredItems.firstIndex(where: { $0.id == item.id }) {
            appState.searchState.selectedIndex = idx
        }
        updateQuickLook(for: item)
    }

    /// Updates an already-open Quick Look popover to preview `item`.
    /// - Parameter item: Next clipboard item to preview.
    private func updateQuickLook(for item: ClipboardItem) {
        guard quickLookPanel != nil else { return }
        showQuickLook(item: item)
    }

    /// Dismisses the Quick Look popover and returns key focus to the history shelf.
    private func hideQuickLook() {
        removeQuickLookGestureMonitor()
        appState?.editingClipID = nil
        quickLookPanel?.orderOut(nil)
        quickLookPanel = nil
        quickLookSession = nil
        panel?.makeKey()
    }

    private func removeKeyMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let monitor = flagsMonitor {
            NSEvent.removeMonitor(monitor)
            flagsMonitor = nil
        }
        commandHeldChanged(false)
    }

    /// Shows the tab numbers once ⌘ has been held on its own for a moment,
    /// so quick chords (⌘Z, ⌘V, ⌘1) don't flash them (#53).
    private func commandHeldChanged(_ held: Bool) {
        tabHintTask?.cancel()
        tabHintTask = nil
        guard held, isVisible else {
            appState?.showsTabShortcutHints = false
            return
        }
        tabHintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self, self.isVisible else { return }
            self.appState?.showsTabShortcutHints = true
        }
    }

    /// Wraps the SwiftUI content in a plain container so it can be offset
    /// inside the panel. Anything pushed outside the panel frame is clipped by
    /// the window surface, which is what makes the slide read as a reveal.
    private func makeContentView(
        modelContainer: ModelContainer,
        appState: AppState,
        size: NSSize
    ) -> NSView {
        let host = NSHostingView(
            rootView: HistoryPanelView()
                .environment(appState)
                .modelContainer(modelContainer)
                .tint(DesignTokens.Brand.adaptiveAccent)
        )
        host.frame = NSRect(origin: .zero, size: size)

        // The slide view carries the rounded corners and the shadow, so the
        // shadow moves with the content instead of popping in after the slide.
        let slide = PanelSlideView(content: host, cornerRadius: topCornerRadius)
        slide.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height - shadowInset)

        let container = PanelContentContainer(frame: NSRect(origin: .zero, size: size))
        container.topInset = shadowInset
        container.wantsLayer = true
        // The window clips whatever slides below its bottom edge; the container
        // must not clip as well, or the shadow above the content is cut off.
        container.layer?.masksToBounds = false
        container.addSubview(slide)
        container.hostedView = slide

        contentHost = slide
        contentContainer = container
        return container
    }

    /// The part of the panel people see: the window minus the transparent
    /// shadow band at its top. nil while there is no panel.
    private var visiblePanelFrame: NSRect? {
        guard let panel else { return nil }
        var frame = panel.frame
        frame.size.height -= shadowInset
        // Leave out the side shadow bands as well.
        frame = frame.insetBy(dx: contentContainer?.sideInset ?? 0, dy: 0)
        return frame
    }

    /// Spans the share of the screen's usable width set in Settings >
    /// Appearance > Panel Width, centered, at the panel's height plus the
    /// shadow band above it and, when narrower than the screen, beside it.
    /// - Parameters:
    ///   - screenFrame: The usable area (`visibleFrame`) of the target screen.
    ///   - y: The panel's bottom edge in screen coordinates.
    private func panelFrame(in screenFrame: NSRect, y: CGFloat) -> NSRect {
        let inset = sideInset
        // Width people see, in whole points so the centered panel doesn't land
        // on half pixels, leaving room for both side bands on screen.
        let visibleWidth = min(
            (screenFrame.width * PanelWidth.fraction).rounded(),
            screenFrame.width - inset * 2
        )
        // The window, side bands included.
        let width = visibleWidth + inset * 2
        return NSRect(
            x: screenFrame.minX + ((screenFrame.width - width) / 2).rounded(),
            y: y,
            width: width,
            height: baseHeight + shadowInset
        )
    }
}
