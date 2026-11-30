// Modified for Popback on 2026-11-30. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ApplicationServices
import os.log
import Security

/// Optional "paste into the active app": after a clip is copied and the panel
/// closes, Popback presses ⌘V for the user. On by default. Posting a key
/// event needs Accessibility permission, and without it the clip is only
/// copied, exactly as when the setting is off.
@MainActor
enum DirectPaste {
    /// Logger for Accessibility recovery and TCC reset diagnostics.
    nonisolated private static let logger = Logger(popbackCategory: "DirectPaste")
    /// Delay after `tccutil reset` so `tccd` commits before querying or prompting.
    nonisolated private static let tccResetSettleDuration: Duration = .milliseconds(200)
    /// UserDefaults key for Settings > Pasting > Paste into the Active App. Missing means on.
    nonisolated static let enabledDefaultsKey = "pasteIntoActiveApp"
    /// Whether Direct Paste is enabled before the user changes the setting.
    nonisolated static let enabledByDefault = true

    /// Stamped on the ⌘V events Popback posts, so they can be told apart from
    /// the user's own ⌘V.
    nonisolated static let syntheticEventMarker: Int64 = 0x506F_7062_6163_6B // "Popback"

    static var isEnabled: Bool {
        isEnabled(in: .standard)
    }

    /// Reads whether Direct Paste is enabled from the given `UserDefaults` store.
    /// - Parameter defaults: Preferences store to inspect.
    nonisolated static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: enabledDefaultsKey) as? Bool ?? enabledByDefault
    }

    /// Persists the Direct Paste toggle to standard user defaults.
    /// - Parameter enabled: Desired Direct Paste preference.
    static func setEnabled(_ enabled: Bool) {
        setEnabled(enabled, in: .standard)
    }

    /// Persists the Direct Paste toggle into the given `UserDefaults` store.
    /// - Parameters:
    ///   - enabled: Desired Direct Paste preference.
    ///   - defaults: Preferences store to update.
    nonisolated static func setEnabled(_ enabled: Bool, in defaults: UserDefaults) {
        defaults.set(enabled, forKey: enabledDefaultsKey)
    }

    /// Reads the Accessibility grant live. `CGPreflightPostEventAccess` kept
    /// answering true inside a running process after the grant was removed in
    /// System Settings, so the settings warning never appeared and ⌘V was
    /// silently dropped. The Accessibility grant alone is enough to post it.
    static var hasPermission: Bool {
        AXIsProcessTrusted()
    }

    /// Whether the next paste should be followed by ⌘V.
    static var isReady: Bool {
        isEnabled && hasPermission
    }

    /// Requests Accessibility access when the user explicitly enables simulated key presses.
    @discardableResult
    static func requestPermission() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Prompts for Accessibility permission and opens System Settings directly
    /// to the Accessibility list, since macOS may suppress repeat system prompts
    /// after permission was manually toggled off.
    static func openAccessibilitySettingsWithPrompt() {
        requestPermission()
        openAccessibilitySettings()
    }

    /// Returns a stable fingerprint for the currently running binary so ad-hoc rebuilds
    /// and app updates can be detected accurately. Prefers the binary's cryptographic CDHash
    /// (`kSecCodeInfoUnique`) and falls back to marketing version + build number.
    /// - Parameter bundle: Bundle whose version metadata supplies the fallback string.
    /// - Returns: Non-empty build fingerprint string.
    nonisolated static func currentBuildFingerprint(bundle: Bundle = .main) -> String {
        if let cdhash = currentCodeDirectoryHash() {
            return "cdhash:\(cdhash)"
        }
        /// Marketing version from Info.plist used when code signing info is unavailable.
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        /// Bundle build number from Info.plist used alongside the marketing version.
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "version:\(version) (\(build))"
    }

    /// Clears only this Popback build's stale TCC Accessibility entry via `/usr/bin/tccutil`.
    /// - Parameter bundleIdentifier: Target bundle identifier; must match Popback's identifier prefix.
    /// - Returns: `true` when `tccutil` exits cleanly with status 0.
    nonisolated static func resetAccessibilityEntry(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) async -> Bool {
        guard let arguments = AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: bundleIdentifier) else {
            logger.error("Skipped tccutil reset because bundle identifier is invalid.")
            return false
        }
        return await Task.detached(priority: .userInitiated) {
            /// Subprocess invoking macOS's `tccutil` scoped to Popback's bundle identifier.
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                /// Whether `tccutil` exited cleanly without errors.
                let succeeded = process.terminationStatus == 0
                if !succeeded {
                    logger.warning("tccutil reset exited with status \(process.terminationStatus)")
                }
                return succeeded
            } catch {
                logger.error("Failed to launch tccutil: \(error.localizedDescription)")
                return false
            }
        }.value
    }

    /// Clears Popback's stale Accessibility entry, lets `tccd` commit the removal, and
    /// opens System Settings with a fresh authorization prompt.
    /// - Returns: `true` when the stale entry reset succeeded before opening Settings.
    @discardableResult
    static func resetAndOpenAccessibilitySettings() async -> Bool {
        /// Outcome of clearing the stale TCC entry before prompting.
        let resetSucceeded = await resetAccessibilityEntry()
        if resetSucceeded {
            try? await Task.sleep(for: tccResetSettleDuration)
        }
        openAccessibilitySettingsWithPrompt()
        return resetSucceeded
    }

    /// Reads the current process's Code Directory Hash (CDHash) from Security.framework.
    /// - Returns: Lowercase hex CDHash string, or `nil` when signing metadata cannot be queried.
    nonisolated private static func currentCodeDirectoryHash() -> String? {
        /// Dynamic code reference representing the running process.
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
            return nil
        }
        /// Static code reference required by `SecCodeCopySigningInformation`.
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        /// Signing dictionary containing `kSecCodeInfoUnique` (the binary's CDHash).
        var signingInfo: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &signingInfo) == errSecSuccess,
              let info = signingInfo as? [String: Any],
              let uniqueData = info[kSecCodeInfoUnique as String] as? Data,
              !uniqueData.isEmpty else {
            return nil
        }
        return uniqueData.map { String(format: "%02x", $0) }.joined()
    }

    /// Sends ⌘V to whichever app has keyboard focus. Call only after the
    /// panel is off screen, or the panel itself receives it.
    @discardableResult
    static func sendPasteShortcut() -> Bool {
        sendCommandShortcut(keyCode: PasteKeyCode.current(), suppressesLocalKeys: true)
    }

    /// Sends ⌘C to whichever app has keyboard focus.
    @discardableResult
    static func sendCopyShortcut() -> Bool {
        // The queue shortcut is already let go (`SelectionCopy.waitForRelease`),
        // so nothing held can mix in, and the user may already be pressing ⌘C.
        sendCommandShortcut(keyCode: PasteKeyCode.currentCopy(), suppressesLocalKeys: false)
    }

    /// Sends Command plus a key to whichever app has keyboard focus.
    /// - Parameters:
    ///   - keyCode: the key pressed with Command
    ///   - suppressesLocalKeys: drop the user's own key presses for a moment
    ///     (0.25 s by default) after posting, so keys still held can't mix in.
    ///     Off when the user may be typing right away.
    /// - Returns: whether the events were posted
    private static func sendCommandShortcut(keyCode: CGKeyCode, suppressesLocalKeys: Bool) -> Bool {
        guard hasPermission else { return false }

        /// Source of the posted events.
        let source = CGEventSource(stateID: .combinedSessionState)
        if suppressesLocalKeys {
            // Keep keys the user is still holding from mixing into the shortcut.
            source?.setLocalEventsFilterDuringSuppressionState(
                [.permitLocalMouseEvents, .permitSystemDefinedEvents],
                state: .eventSuppressionStateSuppressionInterval
            )
        } else {
            // No suppression interval: the user's next keys go through at once.
            source?.localEventsSuppressionInterval = 0
        }

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            return false
        }
        // Include the left Command device bit; some apps ignore a Command flag
        // that no physical side key accounts for.
        let flags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x0000_0008)
        keyDown.flags = flags
        keyUp.flags = flags
        keyDown.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        keyUp.setIntegerValueField(.eventSourceUserData, value: syntheticEventMarker)
        keyDown.post(tap: .cgSessionEventTap)
        keyUp.post(tap: .cgSessionEventTap)
        return true
    }
}
