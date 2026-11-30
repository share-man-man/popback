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
}
