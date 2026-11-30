import AppKit
import SwiftUI
import XCTest

@MainActor
final class PinboardColorTests: XCTestCase {
    func testResolveRoundTripsAllPresetsAndFallsBackToGraphite() {
        XCTAssertEqual(PinboardColor.resolve(nil), PinboardColor.defaultColor)
        XCTAssertEqual(PinboardColor.resolve(""), PinboardColor.defaultColor)
        XCTAssertEqual(PinboardColor.resolve("unknown-future-token"), PinboardColor.defaultColor)

        for preset in PinboardColor.allCases {
            XCTAssertEqual(PinboardColor.resolve(preset.rawValue), preset)
        }
    }

    func testNextSuggestedPrefersUnusedVibrantColorsAndBalancesRepeats() {
        // First pinboard gets the primary brand color.
        XCTAssertEqual(PinboardColor.nextSuggested(avoiding: []), .terracotta)
        // Neutral graphite boards do not consume vibrant slots.
        XCTAssertEqual(PinboardColor.nextSuggested(avoiding: [.graphite, .graphite]), .terracotta)
        // Subsequent boards advance through unused vibrant presets in palette order.
        XCTAssertEqual(PinboardColor.nextSuggested(avoiding: [.terracotta]), .amber)
        XCTAssertEqual(PinboardColor.nextSuggested(avoiding: [.terracotta, .amber]), .coral)

        // Once every vibrant preset is used once, wrap back to the first vibrant preset.
        XCTAssertEqual(PinboardColor.nextSuggested(avoiding: PinboardColor.vibrantCases), .terracotta)

        /// All vibrant presets used once, plus extra usage on terracotta so amber becomes the least used.
        let skewed = PinboardColor.vibrantCases + [.terracotta]
        XCTAssertEqual(PinboardColor.nextSuggested(avoiding: skewed), .amber)
    }

    func testPinboardModelColorDefaultsAndMutation() {
        /// Newly created pinboard omitting an explicit color token.
        let board = Pinboard(name: "Work")
        XCTAssertNil(board.colorName)
        XCTAssertEqual(board.color, .graphite)

        board.color = .teal
        XCTAssertEqual(board.colorName, PinboardColor.teal.rawValue)
        XCTAssertEqual(board.color, .teal)

        // Unknown raw tokens from future versions must resolve safely without crashing.
        board.colorName = "ultraviolet"
        XCTAssertEqual(board.color, .graphite)
    }

    func testMenuDotImageUsesExpectedCanvasAndNonTemplateRendering() {
        /// Expected square menu icon size.
        let expectedSize = NSSize(
            width: DesignTokens.Nav.menuDotCanvasSize,
            height: DesignTokens.Nav.menuDotCanvasSize
        )
        for preset in PinboardColor.allCases {
            /// Menu dot rendered for `preset`.
            let image = preset.menuDotImage()
            XCTAssertEqual(image.size, expectedSize)
            XCTAssertFalse(image.isTemplate)
        }
    }

    func testTabSelectedBackgroundRespectsNeutralAndVibrantModes() {
        /// Neutral default must preserve the standard navigation active capsule fill.
        XCTAssertEqual(
            PinboardColor.graphite.tabSelectedBackground(for: .light),
            DesignTokens.Nav.activeBackground(for: .light)
        )
        XCTAssertEqual(
            PinboardColor.graphite.tabSelectedBackground(for: .dark),
            DesignTokens.Nav.activeBackground(for: .dark)
        )
        /// Vibrant presets apply a distinct tinted active fill rather than plain neutral gray.
        XCTAssertNotEqual(
            PinboardColor.terracotta.tabSelectedBackground(for: .light),
            DesignTokens.Nav.activeBackground(for: .light)
        )
        XCTAssertNotEqual(
            PinboardColor.teal.tabSelectedBackground(for: .dark),
            DesignTokens.Nav.activeBackground(for: .dark)
        )
    }
}
