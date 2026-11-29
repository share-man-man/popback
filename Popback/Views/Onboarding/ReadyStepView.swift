// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import KeyboardShortcuts

/// Step 3 of onboarding: clean minimalist completion screen.
struct ReadyStepView: View {
    /// Token incremented when global shortcuts change so the subtitle stays accurate.
    let shortcutRefreshToken: Int

    /// Live display model for the history panel shortcut.
    private var historyShortcut: OnboardingShortcutDisplay {
        OnboardingShortcutDisplay(
            description: KeyboardShortcuts.getShortcut(for: .toggleHistoryPanel)?.description
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            OnboardingCompletionEmblem()

            Text("You're all set")
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(.primary)
                .padding(.top, 20)

            subtitleView
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
                .id(shortcutRefreshToken)

            Spacer(minLength: 24)
        }
        .padding(.horizontal, DesignTokens.Onboarding.horizontalPadding)
    }

    /// Ultra-brief single-line hint adapting to whether a history shortcut is configured.
    @ViewBuilder
    private var subtitleView: some View {
        if let shortcutText = historyShortcut.rawText {
            Text("Press \(Text(verbatim: shortcutText).bold().foregroundStyle(Color.primary)) anytime.")
        } else {
            Text("Ready in your menu bar.")
        }
    }
}
