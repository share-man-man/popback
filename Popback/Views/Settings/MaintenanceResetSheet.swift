// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Multi-select sheet presented from Settings > About > Maintenance allowing the user
/// to choose low-risk cache/prompt resets as well as optional sensitive data resets.
@MainActor
struct MaintenanceResetSheet: View {
    /// Callback invoked with the user's confirmed reset categories.
    let onConfirm: (Set<ResetOption>) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    /// Pre-selects only safe non-destructive items; sensitive items start unchecked.
    @State private var selectedOptions: Set<ResetOption> = ResetOption.defaultSelection

    /// Whether the current selection includes any preference or user-data category.
    private var includesSensitive: Bool {
        ResetOption.containsSensitive(selectedOptions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    optionGroup(
                        title: "Prompts & Cache",
                        options: ResetOption.standardOptions
                    )

                    optionGroup(
                        title: "Settings & Sensitive Data",
                        options: ResetOption.sensitiveOptions
                    )

                    if includesSensitive {
                        sensitiveWarning
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }

            Divider()

            footer
        }
        .frame(width: 440)
        .fixedSize(horizontal: true, vertical: true)
        .animation(.easeInOut(duration: 0.18), value: includesSensitive)
    }

    /// Top sheet title and concise subtitle.
    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Reset App Data")
                .font(.system(size: 16, weight: .semibold))
            Text("Choose which items to reset. Sensitive data is unchecked by default.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignTokens.Onboarding.headerBackdrop(for: colorScheme))
        .overlay(alignment: .bottom) {
            Divider().opacity(0.6)
        }
    }

    /// Renders a grouped card of checkboxes for a set of reset categories.
    /// - Parameters:
    ///   - title: Localized group heading.
    ///   - options: Ordered list of reset options shown in this group.
    private func optionGroup(title: LocalizedStringKey, options: [ResetOption]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    optionRow(for: option)
                    if index < options.count - 1 {
                        Divider()
                            .opacity(0.55)
                            .padding(.horizontal, 12)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(DesignTokens.Onboarding.cardFill(for: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DesignTokens.Onboarding.cardBorder(for: colorScheme))
            )
        }
    }

    /// Single checkbox row representing one `ResetOption`.
    /// - Parameter option: Reset category toggled by this row.
    private func optionRow(for option: ResetOption) -> some View {
        /// Binding synchronizing this option's membership inside `selectedOptions`.
        let isSelected = Binding<Bool>(
            get: { selectedOptions.contains(option) },
            set: { checked in
                if checked {
                    selectedOptions.insert(option)
                } else {
                    selectedOptions.remove(option)
                }
            }
        )

        return Toggle(isOn: isSelected) {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                Text(option.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 4)
        }
        .toggleStyle(.checkbox)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Warning banner displayed whenever any sensitive option is checked.
    private var sensitiveWarning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.red)
                .padding(.top, 1)
            Text("Deleted clips, pinboards, excluded apps, and settings cannot be undone. Export a backup in General first if needed.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.red.opacity(colorScheme == .dark ? 0.14 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.red.opacity(colorScheme == .dark ? 0.28 : 0.20))
        )
    }

    /// Bottom action bar with Cancel and context-aware Reset button.
    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancel") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)

            Button(role: includesSensitive ? .destructive : nil) {
                /// Snapshot of options confirmed by the user.
                let confirmed = selectedOptions
                dismiss()
                onConfirm(confirmed)
            } label: {
                Text("Reset Selected")
            }
            .buttonStyle(.borderedProminent)
            .tint(includesSensitive ? .red : DesignTokens.Brand.accent)
            .disabled(selectedOptions.isEmpty)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }
}

private extension ResetOption {
    /// Localized checkbox title shown in `MaintenanceResetSheet`.
    var title: LocalizedStringKey {
        switch self {
        case .promptsAndTips:
            return "Dismissed Prompts & Welcome Tour"
        case .windowAndCache:
            return "Window Layout & Temporary Cache"
        case .preferences:
            return "Preferences & Shortcuts"
        case .excludedApps:
            return "Excluded Apps"
        case .clipboardHistory:
            return "Clipboard History"
        case .pinboards:
            return "Pinboards"
        }
    }

    /// Concise localized description clarifying the scope of each reset option.
    var detail: LocalizedStringKey {
        switch self {
        case .promptsAndTips:
            return "Shows dismissed tips, the welcome tour, and skipped updates again."
        case .windowAndCache:
            return "Resets Clip Queue window size/position and clears image caches."
        case .preferences:
            return "Restores appearance, general, pasting, privacy switches, and shortcuts to defaults."
        case .excludedApps:
            return "Clears all apps from your privacy exclusion list."
        case .clipboardHistory:
            return "Deletes unpinned clipboard history. Pinned items are kept unless Pinboards is also selected."
        case .pinboards:
            return "Deletes all pinboards. Clips stay in history unless Clipboard History is also selected."
        }
    }
}
