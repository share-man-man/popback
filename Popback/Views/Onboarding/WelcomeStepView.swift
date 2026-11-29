// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import KeyboardShortcuts

/// Step 1 of onboarding: presents History Panel, Clip Queue, and Quick Look Preview
/// in three uniform cards (top-left title, top-right shortcut control, bottom screenshot)
/// without scrolling.
struct WelcomeStepView: View {
    /// Callback notifying the parent view while the single-key Quick Look recorder captures input.
    let onLocalKeyRecordingChange: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme

    /// Shared layout constants for the onboarding window.
    private typealias Tokens = DesignTokens.Onboarding

    var body: some View {
        VStack(spacing: 0) {
            brandHeader
                .padding(.top, 16)
                .padding(.bottom, 10)

            VStack(spacing: 10) {
                featureCard(
                    title: "History Panel",
                    info: "Combine at least one of \u{2318}, \u{2325} or \u{2303} with a key, like \u{2325}V or \u{2303}\u{21e7}P. Function keys (F1\u{2013}F12) work on their own. Shift alone isn't supported by macOS.",
                    assetName: Tokens.historyPreviewAssetName,
                    fillsWidth: true
                ) {
                    KeyboardShortcuts.Recorder(for: .toggleHistoryPanel)
                }

                featureCard(
                    title: "Clip Queue",
                    info: "Defaults to \u{2303}\u{2318}C. While the queue is on, everything you copy joins it, and each \u{2318}V pastes the next item in order.",
                    assetName: Tokens.clipQueuePreviewAssetName,
                    fillsWidth: false
                ) {
                    KeyboardShortcuts.Recorder(for: .toggleClipQueue)
                }

                featureCard(
                    title: "Quick Look Preview",
                    info: "A single key with no modifiers. It only works while the Popback panel is open, so it won't clash with other apps.",
                    assetName: Tokens.quickLookPreviewAssetName,
                    fillsWidth: false
                ) {
                    LocalKeyRecorderView(onRecordingChange: onLocalKeyRecordingChange)
                }
            }
            .padding(.horizontal, Tokens.horizontalPadding)

            Spacer(minLength: 0)
        }
    }

    /// Compact inline brand header anchored above the three feature cards.
    private var brandHeader: some View {
        HStack(spacing: 9) {
            OnboardingAppIcon(size: 30, shadowRadius: 5)
            Text(verbatim: "Popback")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.primary)
        }
    }

    /// Uniform feature card with title on the top-left, shortcut recorder on the top-right,
    /// and the feature screenshot centered beneath.
    /// - Parameters:
    ///   - title: Concise localized feature name.
    ///   - info: Hover tooltip explaining the shortcut behavior.
    ///   - assetName: Image asset name inside `Assets.xcassets`.
    ///   - fillsWidth: Whether the screenshot spans full card width or uses a fixed compact height.
    ///   - recorder: Interactive shortcut control placed in the top-right corner.
    private func featureCard<Recorder: View>(
        title: LocalizedStringKey,
        info: LocalizedStringKey,
        assetName: String,
        fillsWidth: Bool,
        @ViewBuilder recorder: () -> Recorder
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    InfoHoverButton(text: info)
                }
                Spacer(minLength: 8)
                recorder()
            }

            previewImage(assetName: assetName, fillsWidth: fillsWidth)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Tokens.cardCornerRadius, style: .continuous)
                .fill(Tokens.cardFill(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.cardCornerRadius, style: .continuous)
                .strokeBorder(Tokens.cardBorder(for: colorScheme))
        )
    }

    /// Framed screenshot rendered either edge-to-edge (wide strip) or centered at a uniform height.
    /// - Parameters:
    ///   - assetName: Image asset name inside `Assets.xcassets`.
    ///   - fillsWidth: `true` for wide horizontal screenshots like History Panel; `false` for floating panels.
    @ViewBuilder
    private func previewImage(assetName: String, fillsWidth: Bool) -> some View {
        /// Base rounded screenshot image with crisp border and subtle elevation shadow.
        let framed = Image(assetName)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: fillsWidth ? nil : Tokens.compactPreviewHeight)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.previewCornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.previewCornerRadius, style: .continuous)
                    .strokeBorder(Tokens.cardBorder(for: colorScheme), lineWidth: 0.75)
            )
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.30 : 0.10),
                radius: 6,
                y: 2
            )

        if fillsWidth {
            framed
        } else {
            framed
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}
