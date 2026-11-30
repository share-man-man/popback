// Modified for Popback on 2026-11-28. SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// Tracks the live Accessibility grant and "Paste into the Active App" toggle
/// across all UI surfaces, debouncing system TCC notifications so rapid toggles
/// never read a stale pre-commit value into HIServices's cache.
@MainActor
@Observable
final class DirectPastePermissionMonitor {
    /// Live Accessibility trust state.
    private(set) var hasPermission = DirectPaste.hasPermission
    /// Mirror of Settings > Pasting > Paste into the Active App for SwiftUI observation.
    private(set) var isEnabled = DirectPaste.isEnabled
    /// True when the automatic stale-entry `tccutil reset` on launch did not succeed.
    private(set) var didAutoResetFail = false
    /// True while a manual "Reset & Re-authorize…" action in Settings is running.
    private(set) var isResettingPermission = false
    /// True when the last manual "Reset & Re-authorize…" call returned a non-zero exit code.
    private(set) var lastManualResetFailed = false
    private var guide = DirectPastePermissionGuide()

    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// Whether the next paste should automatically send ⌘V.
    var isReady: Bool {
        isEnabled && hasPermission
    }

    /// Combined Direct Paste setting and Accessibility grant state for setup UI.
    var setupState: DirectPasteSetupState {
        DirectPasteSetupState(isEnabled: isEnabled, hasPermission: hasPermission)
    }

    /// Whether Direct Paste is enabled while Accessibility permission is off.
    var needsAttention: Bool {
        guide.needsAttention(isEnabled: isEnabled, hasPermission: hasPermission)
    }

    /// Whether the History panel should show its inline Accessibility warning bar.
    var showsPanelBanner: Bool {
        guide.shouldShowPanelBanner(isEnabled: isEnabled, hasPermission: hasPermission)
    }

    #if DEBUG
    /// Simulates granted Accessibility permission for offscreen screenshot capture without touching defaults.
    func assumePermissionGrantedForPreview() {
        hasPermission = true
    }
    #endif

    /// Starts observing system Accessibility notifications and preference changes.
    func start() {
        guard observers.isEmpty else { return }

        // macOS broadcasts this distributed notification a few milliseconds before
        // `tccd` commits the new record; debounce before querying `AXIsProcessTrusted()`.
        let axObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleSettleRefresh()
            }
        }

        let activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }

        let defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isEnabled != DirectPaste.isEnabled else { return }
                self.refresh(force: true)
            }
        }

        observers = [axObserver, activeObserver, defaultsObserver]
        refresh(force: true)
    }

    /// Syncs the setting and live Accessibility grant.
    /// - Parameter force: Pass `false` for passive UI hooks so they do not query
    ///   `AXIsProcessTrusted()` mid-debounce while `tccd` is still committing.
    func refresh(force: Bool = false) {
        if !force, settleTask != nil {
            return
        }
        let enabled = DirectPaste.isEnabled
        let trusted = DirectPaste.hasPermission
        if isEnabled != enabled {
            isEnabled = enabled
        }
        if hasPermission != trusted {
            hasPermission = trusted
        }
        if trusted {
            // Once permission is granted again, clear any prior stale-entry reset failure notices.
            didAutoResetFail = false
            lastManualResetFailed = false
        }
        var updated = guide
        updated.sync(isEnabled: enabled, hasPermission: trusted)
        if updated != guide {
            guide = updated
        }
    }

    /// Consumes the one-time fallback alert budget using the current synced state.
    func consumePastePrompt() -> Bool {
        guide.consumePastePrompt(isEnabled: isEnabled, hasPermission: hasPermission)
    }

    /// Records that the user has already seen an explicit post-update Accessibility prompt,
    /// avoiding a duplicate modal alert on the immediately following paste.
    func markPostUpdatePromptPresented() {
        guide.markPastePrompted()
    }

    /// Evaluates whether this launch followed an ad-hoc update that invalidated Accessibility
    /// permission, silently clearing stale entries for manual updates or clearing and prompting
    /// once after an in-app update relaunch.
    /// - Parameter onPostUpdatePrompt: Invoked on the main actor when an in-app update relaunched
    ///   without Accessibility permission; receives whether the stale TCC entry was cleared.
    func handleLaunchRecovery(
        onPostUpdatePrompt: @escaping @MainActor (_ didClearStaleEntry: Bool) -> Void
    ) {
        guard recoveryTask == nil else { return }
        refresh(force: true)

        /// Current binary fingerprint (CDHash or version+build fallback).
        let currentFingerprint = DirectPaste.currentBuildFingerprint()
        /// Whether the first-run welcome tour has already completed.
        let hasCompletedOnboarding = UserDefaults.standard.bool(forKey: LocalStateReset.onboardingCompletedKey)
        /// Recovery decision based on Direct Paste state, live permission, and persisted fingerprints.
        let action = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: isEnabled,
            hasPermission: hasPermission,
            currentFingerprint: currentFingerprint,
            hasCompletedOnboarding: hasCompletedOnboarding
        )

        guard action != .none else { return }

        recoveryTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.recoveryTask = nil }

            /// Result of clearing any stale TCC entry (`true` when already clear or reset exited 0).
            let didClearStaleEntry: Bool
            if action.shouldResetEntry {
                let resetSucceeded = await DirectPaste.resetAccessibilityEntry()
                guard !Task.isCancelled else { return }
                self.didAutoResetFail = !resetSucceeded
                if resetSucceeded {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                didClearStaleEntry = resetSucceeded
            } else {
                didClearStaleEntry = !self.didAutoResetFail
            }

            guard !Task.isCancelled else { return }
            self.refresh(force: true)

            if action.shouldPresentPostUpdateAlert, self.needsAttention {
                self.markPostUpdatePromptPresented()
                onPostUpdatePrompt(didClearStaleEntry)
            }
        }
    }

    /// Clears Popback's stale Accessibility TCC entry and opens System Settings with a fresh prompt.
    func resetAndOpenAccessibilitySettings() {
        guard !isResettingPermission else { return }
        isResettingPermission = true
        lastManualResetFailed = false

        Task { @MainActor [weak self] in
            guard let self else { return }
            /// Outcome of the manual `tccutil reset` before opening Settings.
            let resetSucceeded = await DirectPaste.resetAndOpenAccessibilitySettings()
            self.isResettingPermission = false
            self.lastManualResetFailed = !resetSucceeded
            if resetSucceeded {
                self.didAutoResetFail = false
            }
            self.refresh(force: true)
        }
    }

    /// Hides the panel's inline warning bar for the current revocation.
    func dismissPanelBanner() {
        guide.dismissPanelBanner()
    }

    /// Turns "Paste into the Active App" on or off, requesting Accessibility permission when needed.
    /// - Parameter enabled: Desired direct-paste state.
    func setEnabled(_ enabled: Bool) {
        DirectPaste.setEnabled(enabled)
        if enabled, !DirectPaste.hasPermission {
            DirectPaste.requestPermission()
        }
        refresh(force: true)
    }

    /// Turns off "Paste into the Active App" and clears any warning state.
    func disableDirectPaste() {
        setEnabled(false)
    }

    /// Resets selected prompt flags, local defaults, and temporary files via `LocalStateReset`.
    /// - Parameters:
    ///   - options: Reset categories chosen by the user.
    ///   - defaults: UserDefaults store to update.
    ///   - tempDirectory: Directory containing transient image files.
    func resetLocalState(
        options: Set<ResetOption> = ResetOption.defaultSelection,
        defaults: UserDefaults = .standard,
        tempDirectory: URL? = PasteService.tempDirectoryURL
    ) {
        LocalStateReset.reset(
            options: options,
            guide: &guide,
            defaults: defaults,
            tempDirectory: tempDirectory
        )
        refresh(force: true)
    }

    private func scheduleSettleRefresh() {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            self.settleTask = nil
            self.refresh(force: true)
        }
    }
}
