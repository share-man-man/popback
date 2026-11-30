// Modified for Popback on 2026-11-30. SPDX-License-Identifier: GPL-3.0-only
import XCTest

final class DirectPastePermissionGuideTests: XCTestCase {
    func testDirectPasteDefaultsToEnabledAndRespectsStoredOverride() throws {
        /// Isolated UserDefaults suite avoiding any host preference mutation.
        let suiteName = "io.github.share-man-man.popback.tests.\(UUID().uuidString)"
        /// Ephemeral defaults store representing a fresh installation.
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertTrue(DirectPaste.enabledByDefault)
        XCTAssertTrue(DirectPaste.isEnabled(in: defaults))

        // Explicit user disable persists as false.
        DirectPaste.setEnabled(false, in: defaults)
        XCTAssertFalse(DirectPaste.isEnabled(in: defaults))

        // Removing the stored preference restores the first-install default.
        defaults.removeObject(forKey: DirectPaste.enabledDefaultsKey)
        XCTAssertTrue(DirectPaste.isEnabled(in: defaults))
    }

    func testSetupStateCoversDisabledNeedsPermissionAndReady() {
        XCTAssertEqual(DirectPasteSetupState(isEnabled: false, hasPermission: false), .disabled)
        XCTAssertEqual(DirectPasteSetupState(isEnabled: false, hasPermission: true), .disabled)
        XCTAssertEqual(DirectPasteSetupState(isEnabled: true, hasPermission: false), .needsPermission)
        XCTAssertEqual(DirectPasteSetupState(isEnabled: true, hasPermission: true), .ready)
    }

    func testNoGuidanceWhenDisabledOrGranted() {
        var guide = DirectPastePermissionGuide()

        XCTAssertFalse(guide.needsAttention(isEnabled: false, hasPermission: false))
        XCTAssertFalse(guide.shouldShowPanelBanner(isEnabled: false, hasPermission: false))
        XCTAssertFalse(guide.consumePastePrompt(isEnabled: false, hasPermission: false))

        XCTAssertFalse(guide.needsAttention(isEnabled: true, hasPermission: true))
        XCTAssertFalse(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: true))
        XCTAssertFalse(guide.consumePastePrompt(isEnabled: true, hasPermission: true))
    }

    func testRevocationShowsBannerAndPromptsOnceOnPaste() {
        var guide = DirectPastePermissionGuide()

        XCTAssertTrue(guide.needsAttention(isEnabled: true, hasPermission: false))
        XCTAssertTrue(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: false))

        // First fallback paste prompts; subsequent pastes do not nag.
        XCTAssertTrue(guide.consumePastePrompt(isEnabled: true, hasPermission: false))
        XCTAssertFalse(guide.consumePastePrompt(isEnabled: true, hasPermission: false))

        // Banner stays available until dismissed or resolved.
        XCTAssertTrue(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: false))
    }

    func testDismissingBannerAlsoSuppressesPasteAlertForCurrentRevocation() {
        var guide = DirectPastePermissionGuide()

        guide.dismissPanelBanner()

        XCTAssertTrue(guide.needsAttention(isEnabled: true, hasPermission: false))
        XCTAssertFalse(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: false))
        XCTAssertFalse(guide.consumePastePrompt(isEnabled: true, hasPermission: false))
    }

    func testRestoringPermissionResetsGuidanceForFutureRevocation() {
        var guide = DirectPastePermissionGuide()

        guide.dismissPanelBanner()
        XCTAssertFalse(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: false))

        // Permission restored in System Settings.
        guide.sync(isEnabled: true, hasPermission: true)
        XCTAssertFalse(guide.needsAttention(isEnabled: true, hasPermission: true))

        // Revoked again later: both banner and one-time alert re-arm.
        XCTAssertTrue(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: false))
        XCTAssertTrue(guide.consumePastePrompt(isEnabled: true, hasPermission: false))
    }

    func testDisablingAndReenablingDirectPasteResetsGuidance() {
        var guide = DirectPastePermissionGuide()

        XCTAssertTrue(guide.consumePastePrompt(isEnabled: true, hasPermission: false))
        XCTAssertFalse(guide.consumePastePrompt(isEnabled: true, hasPermission: false))

        guide.sync(isEnabled: false, hasPermission: false)

        XCTAssertTrue(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: false))
        XCTAssertTrue(guide.consumePastePrompt(isEnabled: true, hasPermission: false))
    }

    func testMarkPastePromptedSuppressesDuplicateAlertWhileKeepingBanner() {
        var guide = DirectPastePermissionGuide()

        guide.markPastePrompted()

        XCTAssertTrue(guide.shouldShowPanelBanner(isEnabled: true, hasPermission: false))
        XCTAssertFalse(guide.consumePastePrompt(isEnabled: true, hasPermission: false))

        // Restoring permission re-arms future revocation prompts.
        guide.sync(isEnabled: true, hasPermission: true)
        XCTAssertTrue(guide.consumePastePrompt(isEnabled: true, hasPermission: false))
    }

    // MARK: - Post-Update Accessibility Recovery

    func testResetArgumentsValidateBundleIdentifierStrictly() {
        XCTAssertEqual(
            AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: AppIdentity.releaseIdentifier),
            ["reset", "Accessibility", AppIdentity.releaseIdentifier]
        )
        XCTAssertEqual(
            AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: "\(AppIdentity.releaseIdentifier).dev"),
            ["reset", "Accessibility", "\(AppIdentity.releaseIdentifier).dev"]
        )
        XCTAssertEqual(
            AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: "  \(AppIdentity.releaseIdentifier).local  "),
            ["reset", "Accessibility", "\(AppIdentity.releaseIdentifier).local"]
        )

        // Never allow empty or unrelated identifiers, which could reset system-wide permissions.
        XCTAssertNil(AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: nil))
        XCTAssertNil(AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: ""))
        XCTAssertNil(AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: "   "))
        XCTAssertNil(AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: "com.apple.finder"))
        XCTAssertNil(AccessibilityRecoveryPlanner.resetArguments(forBundleIdentifier: "\(AppIdentity.releaseIdentifier)-other"))
    }

    func testFreshInstallDoesNotResetOrPrompt() throws {
        /// Isolated defaults domain representing a brand-new installation.
        let (suiteName, defaults) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        /// Action evaluated on first launch before onboarding completes.
        let action = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:031",
            hasCompletedOnboarding: false,
            defaults: defaults
        )

        XCTAssertEqual(action, .none)
        XCTAssertEqual(
            defaults.string(forKey: AccessibilityRecoveryDefaults.lastObservedFingerprintKey),
            "cdhash:031"
        )
        XCTAssertNil(defaults.string(forKey: AccessibilityRecoveryDefaults.lastResetFingerprintKey))
    }

    func testManualUpdateTriggersSilentResetOncePerBuild() throws {
        /// Isolated defaults domain seeded with the prior installed version's fingerprint.
        let (suiteName, defaults) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Prior version 0.3.0 ran with valid permission.
        _ = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: true,
            currentFingerprint: "cdhash:030",
            hasCompletedOnboarding: true,
            defaults: defaults
        )

        // Manual DMG overwrite installs 0.3.1 without triggering the in-app updater flag.
        let firstLaunchAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:031",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(firstLaunchAction, .silentReset)
        XCTAssertTrue(firstLaunchAction.shouldResetEntry)
        XCTAssertFalse(firstLaunchAction.shouldPresentPostUpdateAlert)

        // Relaunching 0.3.1 again before granting permission must not repeat the reset.
        let secondLaunchAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:031",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(secondLaunchAction, .none)
    }

    func testLegacyUpgradeWithoutStoredFingerprintTriggersSilentResetOnce() throws {
        /// Isolated defaults domain simulating an existing 0.3.0/0.3.1 user upgrading for the first time.
        let (suiteName, defaults) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firstLaunchAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:032",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(firstLaunchAction, .silentReset)

        let repeatLaunchAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:032",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(repeatLaunchAction, .none)
    }

    func testInAppUpdateTriggersResetAndActivePromptOnce() throws {
        /// Isolated defaults domain simulating an in-app update relaunch from 0.3.1 to 0.3.2.
        let (suiteName, defaults) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        _ = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: true,
            currentFingerprint: "cdhash:031",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        AccessibilityRecoveryPlanner.markPendingInAppUpdate(fromFingerprint: "cdhash:031", in: defaults)

        let postUpdateAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:032",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(postUpdateAction, .resetAndPrompt)
        XCTAssertTrue(postUpdateAction.shouldResetEntry)
        XCTAssertTrue(postUpdateAction.shouldPresentPostUpdateAlert)
        // One-shot flag must be consumed so subsequent launches do not re-prompt.
        XCTAssertNil(defaults.string(forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey))

        let subsequentLaunchAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:032",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(subsequentLaunchAction, .none)
    }

    func testInAppUpdateRollbackToSameFingerprintDoesNotResetOrPrompt() throws {
        /// Isolated defaults domain simulating a failed replacement script rolling back to the old binary.
        let (suiteName, defaults) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        _ = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:031",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        AccessibilityRecoveryPlanner.markPendingInAppUpdate(fromFingerprint: "cdhash:031", in: defaults)

        let rollbackAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:031",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(rollbackAction, .none)
        XCTAssertNil(defaults.string(forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey))
    }

    func testInAppUpdateWithPreservedPermissionOrDisabledDirectPasteDoesNothing() throws {
        /// Isolated defaults domain verifying zero disruption when permission survives or Direct Paste is off.
        let (suiteName, defaults) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Future Developer ID signed update where macOS preserves Accessibility permission automatically.
        defaults.set("cdhash:039", forKey: AccessibilityRecoveryDefaults.lastResetFingerprintKey)
        AccessibilityRecoveryPlanner.markPendingInAppUpdate(fromFingerprint: "cdhash:040", in: defaults)

        let preservedAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: true,
            currentFingerprint: "cdhash:041",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(preservedAction, .none)
        XCTAssertNil(defaults.string(forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey))
        XCTAssertNil(defaults.string(forKey: AccessibilityRecoveryDefaults.lastResetFingerprintKey))

        // Direct Paste explicitly disabled by the user.
        AccessibilityRecoveryPlanner.markPendingInAppUpdate(fromFingerprint: "cdhash:041", in: defaults)
        let disabledAction = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: false,
            hasPermission: false,
            currentFingerprint: "cdhash:042",
            hasCompletedOnboarding: true,
            defaults: defaults
        )
        XCTAssertEqual(disabledAction, .none)
        XCTAssertNil(defaults.string(forKey: AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey))
    }

    func testInAppUpdateBeforeOnboardingCompletesDowngradesToSilentReset() throws {
        /// Isolated defaults domain verifying post-update modal does not collide with Welcome Tour.
        let (suiteName, defaults) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        AccessibilityRecoveryPlanner.markPendingInAppUpdate(fromFingerprint: "cdhash:031", in: defaults)

        let action = AccessibilityRecoveryPlanner.evaluateLaunch(
            isDirectPasteEnabled: true,
            hasPermission: false,
            currentFingerprint: "cdhash:032",
            hasCompletedOnboarding: false,
            defaults: defaults
        )
        XCTAssertEqual(action, .silentReset)
    }

    func testCurrentBuildFingerprintIsNonEmpty() {
        /// Fingerprint computed for the active test process binary.
        let fingerprint = DirectPaste.currentBuildFingerprint()
        XCTAssertFalse(fingerprint.isEmpty)
        XCTAssertTrue(fingerprint.hasPrefix("cdhash:") || fingerprint.hasPrefix("version:"))
    }

    // MARK: - Helpers

    /// Creates an isolated ephemeral UserDefaults suite for recovery tests.
    private func makeIsolatedDefaults() throws -> (String, UserDefaults) {
        /// Unique suite name scoped to a single test method.
        let suiteName = "io.github.share-man-man.popback.tests.\(UUID().uuidString)"
        /// Ephemeral defaults store leaving host preferences untouched.
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        return (suiteName, defaults)
    }
}
