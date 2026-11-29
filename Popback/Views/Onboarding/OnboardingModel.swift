// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Ordered steps of the Popback welcome tour.
enum OnboardingStep: Int, CaseIterable, Identifiable, Sendable {
    /// Showcases History Panel, Clip Queue, and Quick Look Preview alongside live shortcut configuration.
    case welcome = 0
    /// Lets the user toggle core startup, pasting, feedback, and privacy switches.
    case setup = 1
    /// Final confirmation screen ready to launch into daily use.
    case ready = 2

    /// Stable identifier matching the step's sequential index.
    var id: Int { rawValue }

    /// The step following this one, or `nil` on the final step.
    var next: Self? {
        Self(rawValue: rawValue + 1)
    }

    /// The step preceding this one, or `nil` on the first step.
    var previous: Self? {
        Self(rawValue: rawValue - 1)
    }

    /// Whether this is the opening step of the tour.
    var isFirst: Bool {
        self == .welcome
    }

    /// Whether this is the final step of the tour.
    var isLast: Bool {
        self == .ready
    }
}

/// Direction of a step transition so slide animations match forward and backward navigation.
enum OnboardingTransitionDirection: Equatable, Sendable {
    /// Moving toward a later step (slides in from trailing edge).
    case forward
    /// Moving back to an earlier step (slides in from leading edge).
    case backward

    /// Computes the transition direction between two onboarding steps.
    /// - Parameters:
    ///   - current: Step currently on screen.
    ///   - target: Step being navigated to.
    /// - Returns: `.backward` when moving to an earlier index, otherwise `.forward`.
    static func direction(from current: OnboardingStep, to target: OnboardingStep) -> Self {
        target.rawValue < current.rawValue ? .backward : .forward
    }
}

/// Normalized shortcut display model used by onboarding captions and badges.
struct OnboardingShortcutDisplay: Equatable, Sendable {
    /// Modifier glyphs rendered as separate leading keycaps before the main key label.
    private static let modifierGlyphs: Set<Character> = ["⌃", "⌥", "⇧", "⌘", "⇪"]

    /// Trimmed shortcut string (e.g. `"⌘⇧V"` or `"⌃⌘C"`), or `nil` when cleared by the user.
    let rawText: String?

    /// Whether a shortcut is currently assigned.
    var isConfigured: Bool {
        rawText != nil
    }

    /// Individual keycap tokens extracted from `rawText` (e.g. `["⌃", "⌘", "C"]` or `["⌘", "⇧", "Space"]`).
    var keycaps: [String] {
        guard let rawText else { return [] }
        var result: [String] = []
        /// Index of the first non-modifier character in the shortcut description.
        var keyStart = rawText.startIndex
        while keyStart < rawText.endIndex, Self.modifierGlyphs.contains(rawText[keyStart]) {
            result.append(String(rawText[keyStart]))
            keyStart = rawText.index(after: keyStart)
        }
        if keyStart < rawText.endIndex {
            /// Remaining key label after all leading modifier symbols.
            let keyLabel = String(rawText[keyStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !keyLabel.isEmpty {
                result.append(keyLabel)
            }
        }
        return result
    }

    /// Creates a shortcut display model from an optional shortcut description.
    /// - Parameter description: String returned by `KeyboardShortcuts.Shortcut.description`, or `nil` if unset.
    init(description: String?) {
        /// Whitespace-stripped description so blank values normalize to `nil`.
        let trimmed = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rawText = (trimmed?.isEmpty == false) ? trimmed : nil
    }
}
