// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import XCTest

final class OnboardingModelTests: XCTestCase {
    func testStepOrderAndNavigationBounds() {
        XCTAssertEqual(OnboardingStep.allCases, [.welcome, .setup, .ready])

        XCTAssertTrue(OnboardingStep.welcome.isFirst)
        XCTAssertFalse(OnboardingStep.welcome.isLast)
        XCTAssertNil(OnboardingStep.welcome.previous)
        XCTAssertEqual(OnboardingStep.welcome.next, .setup)

        XCTAssertFalse(OnboardingStep.setup.isFirst)
        XCTAssertFalse(OnboardingStep.setup.isLast)
        XCTAssertEqual(OnboardingStep.setup.previous, .welcome)
        XCTAssertEqual(OnboardingStep.setup.next, .ready)

        XCTAssertFalse(OnboardingStep.ready.isFirst)
        XCTAssertTrue(OnboardingStep.ready.isLast)
        XCTAssertEqual(OnboardingStep.ready.previous, .setup)
        XCTAssertNil(OnboardingStep.ready.next)
    }

    func testTransitionDirectionMatchesStepOrder() {
        XCTAssertEqual(OnboardingTransitionDirection.direction(from: .welcome, to: .setup), .forward)
        XCTAssertEqual(OnboardingTransitionDirection.direction(from: .welcome, to: .ready), .forward)
        XCTAssertEqual(OnboardingTransitionDirection.direction(from: .setup, to: .ready), .forward)

        XCTAssertEqual(OnboardingTransitionDirection.direction(from: .ready, to: .setup), .backward)
        XCTAssertEqual(OnboardingTransitionDirection.direction(from: .ready, to: .welcome), .backward)
        XCTAssertEqual(OnboardingTransitionDirection.direction(from: .setup, to: .welcome), .backward)
    }

    func testShortcutDisplaySplitsModifierAndKeyTokens() {
        /// Default Clip Queue shortcut representation.
        let queueShortcut = OnboardingShortcutDisplay(description: "⌃⌘C")
        XCTAssertTrue(queueShortcut.isConfigured)
        XCTAssertEqual(queueShortcut.rawText, "⌃⌘C")
        XCTAssertEqual(queueShortcut.keycaps, ["⌃", "⌘", "C"])

        /// Default History Panel shortcut representation.
        let historyShortcut = OnboardingShortcutDisplay(description: "⌘⇧V")
        XCTAssertTrue(historyShortcut.isConfigured)
        XCTAssertEqual(historyShortcut.keycaps, ["⌘", "⇧", "V"])

        /// Multi-character key names remain intact as a single trailing keycap.
        let namedKeyShortcut = OnboardingShortcutDisplay(description: "⌥⌘Space")
        XCTAssertEqual(namedKeyShortcut.keycaps, ["⌥", "⌘", "Space"])

        /// Function key without modifiers remains a single keycap.
        let functionKeyShortcut = OnboardingShortcutDisplay(description: "F12")
        XCTAssertEqual(functionKeyShortcut.keycaps, ["F12"])
    }

    func testShortcutDisplayTreatsNilAndBlankAsUnset() {
        /// Cleared shortcut represented by `nil`.
        let nilShortcut = OnboardingShortcutDisplay(description: nil)
        XCTAssertFalse(nilShortcut.isConfigured)
        XCTAssertNil(nilShortcut.rawText)
        XCTAssertTrue(nilShortcut.keycaps.isEmpty)

        /// Whitespace-only description normalizes to unset.
        let blankShortcut = OnboardingShortcutDisplay(description: "   \n ")
        XCTAssertFalse(blankShortcut.isConfigured)
        XCTAssertNil(blankShortcut.rawText)
        XCTAssertTrue(blankShortcut.keycaps.isEmpty)
    }
}
