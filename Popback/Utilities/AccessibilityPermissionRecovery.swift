// Modified for Popback on 2026-11-30. SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Persistent UserDefaults keys shared across Accessibility permission recovery after updates.
enum AccessibilityRecoveryDefaults {
    /// Build fingerprint (CDHash or version+build fallback) observed on the most recent launch.
    nonisolated static let lastObservedFingerprintKey = "lastAccessibilityBuildFingerprint"
    /// Build fingerprint for which an automatic `tccutil reset` has already been attempted.
    nonisolated static let lastResetFingerprintKey = "lastAccessibilityResetFingerprint"
    /// Source build fingerprint recorded right before an in-app update terminates to swap bundles.
    nonisolated static let pendingUpdateFromFingerprintKey = "pendingPostUpdateAccessibilityFromFingerprint"
}

/// Recovery action selected on launch when Direct Paste lacks Accessibility permission.
enum AccessibilityRecoveryAction: Equatable, Sendable {
    /// No automatic TCC cleanup or update prompt is needed.
    case none
    /// Clear the stale Accessibility entry silently (e.g. manual DMG overwrite or legacy upgrade).
    case silentReset
    /// Clear the stale Accessibility entry and actively present the post-update guidance alert.
    case resetAndPrompt
    /// Present the post-update guidance alert without repeating a TCC reset for the same build.
    case promptOnly

    /// Whether this action should invoke `tccutil reset Accessibility <bundleID>` before prompting.
    var shouldResetEntry: Bool {
        switch self {
        case .silentReset, .resetAndPrompt:
            return true
        case .none, .promptOnly:
            return false
        }
    }

    /// Whether this action should proactively present the post-update Accessibility alert.
    var shouldPresentPostUpdateAlert: Bool {
        switch self {
        case .resetAndPrompt, .promptOnly:
            return true
        case .none, .silentReset:
            return false
        }
    }
}

/// Pure decision logic for detecting stale TCC Accessibility entries after ad-hoc app updates
/// and building safe `tccutil` arguments scoped strictly to Popback's bundle identifier.
enum AccessibilityRecoveryPlanner {
    /// TCC service name targeted when clearing a stale Accessibility entry.
    nonisolated static let accessibilityServiceName = "Accessibility"

    /// Builds validated arguments for `/usr/bin/tccutil` targeting only Popback's bundle identifier.
    ///
    /// Rejects empty or foreign bundle identifiers so `tccutil reset Accessibility` can never
    /// execute without a bundle identifier and wipe system-wide Accessibility permissions.
    /// - Parameter bundleIdentifier: Candidate bundle identifier for the running Popback build.
    /// - Returns: Argument list `["reset", "Accessibility", bundleID]`, or `nil` if invalid.
    nonisolated static func resetArguments(forBundleIdentifier bundleIdentifier: String?) -> [String]? {
        guard let rawIdentifier = bundleIdentifier else { return nil }
        /// Whitespace-trimmed bundle identifier verified against Popback's base prefix.
        let trimmed = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed == AppIdentity.releaseIdentifier || trimmed.hasPrefix(AppIdentity.releaseIdentifier + ".") else {
            return nil
        }
        return ["reset", accessibilityServiceName, trimmed]
    }

    /// Records the current build fingerprint immediately before an in-app update relaunches.
    /// - Parameters:
    ///   - fingerprint: Current build fingerprint (CDHash or version+build).
    ///   - defaults: Preferences store shared across the update relaunch.
    nonisolated static func markPendingInAppUpdate(
        fromFingerprint fingerprint: String,
        in defaults: UserDefaults = .standard
    ) {
        /// Normalized fingerprint written only when non-empty.
        let trimmed = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        defaults.set(trimmed, forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey)
    }

    /// Clears any unconsumed in-app update handoff marker.
    /// - Parameter defaults: Preferences store to clean up.
    nonisolated static func clearPendingInAppUpdate(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey)
    }

    /// Evaluates whether the current launch needs stale Accessibility entry cleanup and/or
    /// an active post-update re-authorization prompt, updating persisted fingerprints accordingly.
    ///
    /// - Parameters:
    ///   - isDirectPasteEnabled: Whether "Paste into the Active App" is currently enabled.
    ///   - hasPermission: Live `AXIsProcessTrusted()` result for the running process.
    ///   - currentFingerprint: Code directory hash (or version+build fallback) of this binary.
    ///   - hasCompletedOnboarding: Whether the first-run welcome tour has already completed.
    ///   - defaults: UserDefaults store backing fingerprint and update-handoff keys.
    /// - Returns: The recovery action to perform on launch.
    nonisolated static func evaluateLaunch(
        isDirectPasteEnabled: Bool,
        hasPermission: Bool,
        currentFingerprint: String,
        hasCompletedOnboarding: Bool,
        defaults: UserDefaults = .standard
    ) -> AccessibilityRecoveryAction {
        /// Pending source fingerprint stored by `AppUpdater` right before relaunching, if any.
        let pendingSourceFingerprint = defaults.string(
            forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey
        )
        // Always consume the one-shot in-app update flag so it can never fire again on a later launch.
        if pendingSourceFingerprint != nil {
            defaults.removeObject(forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey)
        }

        /// Fingerprint persisted by the previous launch of this installation.
        let lastObservedFingerprint = defaults.string(
            forKey: AccessibilityRecoveryDefaults.lastObservedFingerprintKey
        )
        /// Fingerprint for which an automatic `tccutil reset` already ran.
        let lastResetFingerprint = defaults.string(
            forKey: AccessibilityRecoveryDefaults.lastResetFingerprintKey
        )

        // Persist the current binary fingerprint for future update comparisons.
        defaults.set(currentFingerprint, forKey: AccessibilityRecoveryDefaults.lastObservedFingerprintKey)

        // When Direct Paste is off or Accessibility already works (e.g. Developer ID signed build),
        // never reset TCC or interrupt the user.
        guard isDirectPasteEnabled, !hasPermission else {
            if hasPermission {
                defaults.removeObject(forKey: AccessibilityRecoveryDefaults.lastResetFingerprintKey)
            }
            return .none
        }

        /// True only when an in-app update actually swapped to a different binary (not a rollback).
        let isConfirmedInAppUpdate = pendingSourceFingerprint != nil
            && pendingSourceFingerprint != currentFingerprint
        /// True when a manual DMG overwrite replaced the binary, or a pre-recovery build upgraded.
        let isManualOrLegacyUpgrade: Bool
        if let lastObservedFingerprint {
            isManualOrLegacyUpgrade = lastObservedFingerprint != currentFingerprint
        } else {
            // Existing users upgrading from 0.3.0/0.3.1 have completed onboarding without a stored fingerprint.
            isManualOrLegacyUpgrade = hasCompletedOnboarding
        }

        /// Guard ensuring automatic `tccutil reset` executes at most once per binary fingerprint.
        let needsAutomaticReset = lastResetFingerprint != currentFingerprint

        if isConfirmedInAppUpdate {
            // Avoid colliding with the first-run welcome tour if onboarding has not finished yet.
            if !hasCompletedOnboarding {
                guard needsAutomaticReset else { return .none }
                defaults.set(currentFingerprint, forKey: AccessibilityRecoveryDefaults.lastResetFingerprintKey)
                return .silentReset
            }
            if needsAutomaticReset {
                defaults.set(currentFingerprint, forKey: AccessibilityRecoveryDefaults.lastResetFingerprintKey)
                return .resetAndPrompt
            }
            return .promptOnly
        }

        if isManualOrLegacyUpgrade, needsAutomaticReset {
            defaults.set(currentFingerprint, forKey: AccessibilityRecoveryDefaults.lastResetFingerprintKey)
            return .silentReset
        }

        // Same binary without permission (user manually toggled it off) or fresh install before onboarding.
        return .none
    }
}
