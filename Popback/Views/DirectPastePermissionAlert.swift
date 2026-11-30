// Modified for Popback on 2026-11-30. SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// Native warning dialogs shown when Direct Paste lacks Accessibility permission,
/// both on fallback copy-only pastes and immediately after an in-app update relaunch.
@MainActor
enum DirectPastePermissionAlert {
    /// Presents the fallback permission dialog when a paste could not send ⌘V.
    /// - Parameters:
    ///   - showManualRemovalHint: When `true`, includes instructions to remove a stale entry with `−`.
    ///   - onOpenSettings: Invoked when the user chooses to open Accessibility Settings.
    ///   - onTurnOff: Invoked when the user chooses to turn off Direct Paste.
    static func present(
        showManualRemovalHint: Bool = false,
        onOpenSettings: () -> Void,
        onTurnOff: () -> Void
    ) {
        /// Localized app display name inserted into the alert message.
        let appName = Bundle.main.appName
        /// Body copy tailored to whether automatic stale-entry cleanup previously failed.
        let informativeText: String
        if showManualRemovalHint {
            informativeText = String(
                localized: "The clip was copied to your clipboard—press \u{2318}V to paste it. If \(appName) is already turned on in System Settings from an earlier version, select it, remove it with the \u{2212} button, then add \(appName) again with the + button."
            )
        } else {
            informativeText = String(
                localized: "The clip was copied to your clipboard—press \u{2318}V to paste it. Turn on Accessibility for \(appName) in System Settings to paste automatically, or turn off Paste into the Active App."
            )
        }
        presentAlert(
            title: String(localized: "Direct Paste Needs Accessibility Permission"),
            informativeText: informativeText,
            onOpenSettings: onOpenSettings,
            onTurnOff: onTurnOff
        )
    }

    /// Presents a one-time post-update dialog immediately after an in-app update relaunches
    /// without valid Accessibility permission.
    /// - Parameters:
    ///   - appVersion: Newly installed marketing version string (e.g. `"0.3.1"`).
    ///   - didClearStaleEntry: Whether the previous version's stale TCC record was removed automatically.
    ///   - onOpenSettings: Invoked when the user chooses to open Accessibility Settings.
    ///   - onTurnOff: Invoked when the user chooses to turn off Direct Paste.
    static func presentPostUpdate(
        appVersion: String,
        didClearStaleEntry: Bool,
        onOpenSettings: () -> Void,
        onTurnOff: () -> Void
    ) {
        /// Localized app display name inserted into the post-update copy.
        let appName = Bundle.main.appName
        /// Informative explanation describing either the automatic reset or manual fallback steps.
        let informativeText: String
        if didClearStaleEntry {
            informativeText = String(
                localized: "\(appName) was updated to version \(appVersion), and the previous version’s Accessibility entry was cleared automatically. Open System Settings and turn on Accessibility for \(appName) to keep pasting automatically."
            )
        } else {
            informativeText = String(
                localized: "\(appName) was updated to version \(appVersion), so macOS invalidated the previous version’s Accessibility permission. In System Settings, select the old \(appName) entry, remove it with the \u{2212} button, then add \(appName) again with the + button."
            )
        }
        presentAlert(
            title: String(localized: "Re-enable Accessibility After Update"),
            informativeText: informativeText,
            onOpenSettings: onOpenSettings,
            onTurnOff: onTurnOff
        )
    }

    /// Configures and runs the shared warning `NSAlert` layout for Direct Paste guidance.
    /// - Parameters:
    ///   - title: Alert headline text.
    ///   - informativeText: Detailed explanation displayed beneath the headline.
    ///   - onOpenSettings: Callback for the primary "Open Accessibility Settings…" button.
    ///   - onTurnOff: Callback for the secondary "Turn Off Direct Paste" button.
    private static func presentAlert(
        title: String,
        informativeText: String,
        onOpenSettings: () -> Void,
        onTurnOff: () -> Void
    ) {
        NSApp.activate(ignoringOtherApps: true)
        /// Native modal alert guiding the user to restore or disable Direct Paste.
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = informativeText
        alert.addButton(withTitle: String(localized: "Open Accessibility Settings\u{2026}"))
        alert.addButton(withTitle: String(localized: "Turn Off Direct Paste"))
        alert.addButton(withTitle: String(localized: "Not Now"))

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            onOpenSettings()
        case .alertSecondButtonReturn:
            onTurnOff()
        default:
            break
        }
    }
}
