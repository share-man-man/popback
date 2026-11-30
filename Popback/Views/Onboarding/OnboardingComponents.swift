// Modified for Popback on 2026-11-30. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Visual tone for inline onboarding status banners.
enum OnboardingNoticeTone {
    /// Neutral informational note using monochrome hierarchy.
    case info
    /// Brand-tinted guidance prompting a recommended setup action.
    case accent
    /// Warning or required-action prompt (system orange).
    case warning
    /// Positive confirmation state (system green).
    case success

    /// Primary semantic tint used for icon and optional border accent.
    var tint: Color {
        switch self {
        case .info:
            return .secondary
        case .accent:
            return DesignTokens.Brand.adaptiveAccent
        case .warning:
            return .orange
        case .success:
            return Color(nsColor: .systemGreen)
        }
    }
}

/// Grouped rounded surface container matching macOS Settings card aesthetics.
struct OnboardingGroupedCard<Content: View>: View {
    /// Optional section title displayed above the card.
    let title: LocalizedStringKey?
    /// Rows laid out vertically inside the card.
    let content: Content

    @Environment(\.colorScheme) private var colorScheme

    /// Creates a grouped card container.
    /// - Parameters:
    ///   - title: Optional header label above the card.
    ///   - content: Vertical stack of rows rendered inside the card.
    init(title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(spacing: 0) {
                content
            }
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Onboarding.cardCornerRadius)
                    .fill(DesignTokens.Onboarding.cardFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Onboarding.cardCornerRadius)
                    .strokeBorder(DesignTokens.Onboarding.cardBorder(for: colorScheme))
            )
        }
    }
}

/// Subtle horizontal divider separating rows inside an `OnboardingGroupedCard`.
struct OnboardingRowDivider: View {
    var body: some View {
        Divider()
            .opacity(0.55)
            .padding(.horizontal, 14)
    }
}

/// Standard label + trailing control row inside the onboarding setup card.
struct OnboardingSettingRow<Control: View>: View {
    /// Setting title shown on the leading side.
    let title: LocalizedStringKey
    /// Optional concise description below the title.
    let detail: LocalizedStringKey?
    /// Optional hover tooltip text displayed via an info icon next to the title.
    let info: LocalizedStringKey?
    /// Interactive control placed on the trailing edge (recorder or toggle).
    let control: Control

    /// Creates a setting row for the onboarding setup step.
    /// - Parameters:
    ///   - title: Primary row label.
    ///   - detail: Optional secondary description.
    ///   - info: Optional popover explanation shown on hover.
    ///   - control: Trailing SwiftUI control view.
    init(
        title: LocalizedStringKey,
        detail: LocalizedStringKey? = nil,
        info: LocalizedStringKey? = nil,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.detail = detail
        self.info = info
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let info {
                        InfoHoverButton(text: info)
                    }
                }
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Compact inline status banner nested beneath a setting toggle inside a grouped card.
struct OnboardingInlineNotice<Action: View>: View {
    /// Semantic color tone for the banner.
    let tone: OnboardingNoticeTone
    /// SF Symbol drawn on the leading side.
    let symbol: String
    /// Primary status line.
    let title: LocalizedStringKey
    /// Optional secondary guidance line.
    let detail: LocalizedStringKey?
    /// Optional action control placed under the copy.
    let action: Action

    @Environment(\.colorScheme) private var colorScheme

    /// Creates an inline notice strip.
    /// - Parameters:
    ///   - tone: Semantic tint (`.info`, `.accent`, `.warning`, or `.success`).
    ///   - symbol: Leading SF Symbol name.
    ///   - title: Main status copy.
    ///   - detail: Optional second line of explanation.
    ///   - action: Optional action button view.
    init(
        tone: OnboardingNoticeTone,
        symbol: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey? = nil,
        @ViewBuilder action: () -> Action = { EmptyView() }
    ) {
        self.tone = tone
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.action = action()
    }

    /// Background fill keeping `.info` neutral monochrome while preserving semantic tints for guidance and alerts.
    private var backgroundFill: Color {
        switch tone {
        case .info:
            return Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035)
        case .accent, .warning, .success:
            return tone.tint.opacity(colorScheme == .dark ? 0.13 : 0.075)
        }
    }

    /// Subtle stroke matching the notice tone.
    private var borderStroke: Color {
        switch tone {
        case .info:
            return Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.07)
        case .accent, .warning, .success:
            return tone.tint.opacity(colorScheme == .dark ? 0.28 : 0.20)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tone.tint)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11.5, weight: tone == .info ? .regular : .semibold))
                        .foregroundStyle(tone == .info ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            if Action.self != EmptyView.self {
                action
                    .padding(.leading, 22)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(backgroundFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(borderStroke)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 11)
    }
}

/// Interactive step progress pills shown in the onboarding footer.
struct OnboardingStepIndicator: View {
    /// Currently visible step.
    let currentStep: OnboardingStep
    /// Handler invoked when the user clicks a step indicator pill.
    let onSelect: (OnboardingStep) -> Void

    var body: some View {
        HStack(spacing: 7) {
            ForEach(OnboardingStep.allCases) { item in
                /// Whether this indicator represents the active step.
                let isSelected = item == currentStep
                Button {
                    onSelect(item)
                } label: {
                    Capsule()
                        .fill(isSelected ? DesignTokens.Onboarding.accent : Color.primary.opacity(0.18))
                        .frame(width: isSelected ? 18 : 6, height: 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Step \(item.rawValue + 1) of \(OnboardingStep.allCases.count)"))
            }
        }
    }
}
