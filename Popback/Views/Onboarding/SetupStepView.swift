// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Step 2 of onboarding: concise toggle switches for essential startup, pasting, feedback, and privacy options.
struct SetupStepView: View {
    @Environment(AppState.self) private var appState
    /// Persisted preference controlling whether formatted text always pastes as plain text.
    @AppStorage(PasteService.alwaysPlainTextDefaultsKey) private var alwaysPastePlainText = false
    /// Persisted preference controlling subtle copy/paste audio feedback.
    @AppStorage(SoundFeedback.defaultsKey) private var playsSounds = false
    /// Persisted preference skipping confidential pasteboard entries such as passwords.
    @AppStorage(ContentTypeClassifier.ignoresConfidentialDefaultsKey)
    private var ignoresConfidential = ContentTypeClassifier.ignoresMarkedContentByDefault

    /// Live binding bridging the shared Launch at Login coordinator.
    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { appState.launchAtLogin.isEnabled },
            set: { isOn in
                appState.launchAtLogin.setEnabled(isOn)
            }
        )
    }

    /// Live binding bridging the shared Direct Paste monitor.
    private var pasteIntoActiveAppBinding: Binding<Bool> {
        Binding(
            get: { appState.directPastePermission.isEnabled },
            set: { isOn in
                appState.directPastePermission.setEnabled(isOn)
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            compactHeader

            ScrollView(.vertical, showsIndicators: false) {
                switchesCard
                    .padding(.horizontal, DesignTokens.Onboarding.horizontalPadding)
                    .padding(.top, 20)
                    .padding(.bottom, 10)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.directPastePermission.setupState)
        .animation(.easeInOut(duration: 0.2), value: appState.launchAtLogin.status)
        .animation(.easeInOut(duration: 0.2), value: appState.launchAtLogin.lastError)
    }

    /// Minimal header anchoring the toggle-based configuration step.
    private var compactHeader: some View {
        HStack(spacing: 12) {
            OnboardingAppIcon(size: 36, shadowRadius: 6)
            Text("Set up Popback")
                .font(.system(size: 19, weight: .bold))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, DesignTokens.Onboarding.horizontalPadding)
        .padding(.top, 26)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .background(OnboardingHeaderBackdrop())
        .overlay(alignment: .bottom) {
            Divider().opacity(0.55)
        }
    }

    /// Unified grouped card holding the core first-run switches.
    private var switchesCard: some View {
        OnboardingGroupedCard {
            toggleRow(title: "Launch at Login", isOn: launchAtLoginBinding)

            launchAtLoginFeedback

            OnboardingRowDivider()

            toggleRow(
                title: "Paste into the Active App",
                info: "When off, clips are only copied. Turning it on needs Accessibility permission, used only to send \u{2318}V.",
                isOn: pasteIntoActiveAppBinding
            )

            directPasteWarning

            OnboardingRowDivider()

            toggleRow(
                title: "Always Paste as Plain Text",
                info: "Removes fonts, colors, and links from rich text and HTML clips, pasting only the text.",
                isOn: $alwaysPastePlainText
            )

            OnboardingRowDivider()

            toggleRow(title: "Play Sounds", isOn: $playsSounds)

            OnboardingRowDivider()

            toggleRow(
                title: "Ignore Confidential Content",
                info: "Doesn't save passwords and other content that apps mark as confidential.",
                isOn: $ignoresConfidential
            )
        }
    }

    /// Standard onboarding toggle row using a consistent native switch style.
    /// - Parameters:
    ///   - title: Localized label for the toggle.
    ///   - info: Optional hover tooltip explaining the setting.
    ///   - isOn: Live two-way binding to the underlying preference or coordinator.
    private func toggleRow(
        title: LocalizedStringKey,
        info: LocalizedStringKey? = nil,
        isOn: Binding<Bool>
    ) -> some View {
        OnboardingSettingRow(title: title, info: info) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(Text(title))
        }
    }

    /// Contextual notice shown only when Launch at Login requires approval or fails.
    @ViewBuilder
    private var launchAtLoginFeedback: some View {
        if appState.launchAtLogin.status == .requiresApproval {
            OnboardingInlineNotice(
                tone: .warning,
                symbol: "exclamationmark.triangle.fill",
                title: "Allow Popback in Login Items to finish enabling Launch at Login."
            ) {
                actionPill(title: "Open Login Items…", tint: .orange) {
                    appState.launchAtLogin.openSystemSettings()
                }
            }
            .transition(.opacity)
        } else if let error = appState.launchAtLogin.lastError {
            OnboardingInlineNotice(
                tone: .warning,
                symbol: "exclamationmark.triangle.fill",
                title: error == .enableFailed
                    ? "Could not enable Launch at Login. You can also manage it in System Settings > Login Items."
                    : "Could not disable Launch at Login. You can also manage it in System Settings > Login Items."
            ) {
                actionPill(title: "Open Login Items…", tint: .orange) {
                    appState.launchAtLogin.openSystemSettings()
                }
            }
            .transition(.opacity)
        }
    }

    /// Warning banner shown only when Direct Paste is enabled without Accessibility permission.
    @ViewBuilder
    private var directPasteWarning: some View {
        if appState.directPastePermission.setupState == .needsPermission {
            OnboardingInlineNotice(
                tone: .warning,
                symbol: "exclamationmark.triangle.fill",
                title: "Accessibility permission is off, so clips are only copied.",
                detail: "If \(Bundle.main.appName) isn't in the list, add it with the + button."
            ) {
                actionPill(title: "Open Accessibility Settings\u{2026}", tint: .orange) {
                    DirectPaste.openAccessibilitySettingsWithPrompt()
                }
            }
            .transition(.opacity)
        }
    }

    /// Small tinted pill button used inside inline status notices.
    /// - Parameters:
    ///   - title: Localized button label.
    ///   - tint: Accent color for text and background tint.
    ///   - action: Action executed on tap.
    private func actionPill(
        title: LocalizedStringKey,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(tint.opacity(0.16))
                )
        }
        .buttonStyle(.plain)
    }
}
