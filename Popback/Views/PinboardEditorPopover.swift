import SwiftUI

/// Compact popover editor shared by pinboard creation and editing, combining a live
/// color-dot preview, a name field, and the curated preset color palette.
@MainActor
struct PinboardEditorPopover: View {
    /// Localized label for the primary confirmation button (e.g. "Create" or "Save").
    let confirmTitle: LocalizedStringKey
    /// Callback invoked with the trimmed name and selected preset color on confirmation.
    let onSave: (String, PinboardColor) -> Void
    /// Callback invoked when the user cancels without saving.
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var name: String
    @State private var selectedColor: PinboardColor
    @FocusState private var isNameFocused: Bool

    /// Creates a pinboard editor pre-populated with an initial title and color preset.
    /// - Parameters:
    ///   - initialName: Prefilled name shown in the text field.
    ///   - initialColor: Initially selected preset dot color.
    ///   - confirmTitle: Localized title of the confirm action button.
    ///   - onSave: Handler receiving the validated name and selected color.
    ///   - onCancel: Handler dismissing the popover without applying changes.
    init(
        initialName: String,
        initialColor: PinboardColor,
        confirmTitle: LocalizedStringKey,
        onSave: @escaping (String, PinboardColor) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.confirmTitle = confirmTitle
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: initialName)
        _selectedColor = State(initialValue: initialColor)
    }

    /// Trimmed pinboard name validated before enabling submission.
    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.PinboardEditor.sectionSpacing) {
            nameRow
            colorRow
            actionRow
        }
        .padding(DesignTokens.PinboardEditor.contentPadding)
        .frame(width: DesignTokens.PinboardEditor.popoverWidth)
        .task {
            // Focus the name field once AppKit finishes attaching the popover window.
            isNameFocused = true
            try? await Task.sleep(for: .milliseconds(25))
            isNameFocused = true
        }
    }

    /// Live colored dot preview paired with the single-line pinboard name field.
    private var nameRow: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(selectedColor.color(for: colorScheme))
                .frame(
                    width: DesignTokens.PinboardEditor.previewDotSize,
                    height: DesignTokens.PinboardEditor.previewDotSize
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.12),
                            lineWidth: 0.5
                        )
                )
                .animation(.easeInOut(duration: 0.14), value: selectedColor)
                .accessibilityHidden(true)

            TextField("Pinboard name", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .focused($isNameFocused)
                .onSubmit(submit)
        }
    }

    /// Single horizontal row displaying every curated preset color swatch.
    private var colorRow: some View {
        HStack(spacing: DesignTokens.PinboardEditor.swatchSpacing) {
            ForEach(PinboardColor.allCases) { preset in
                PinboardColorSwatch(
                    preset: preset,
                    isSelected: selectedColor == preset,
                    colorScheme: colorScheme
                ) {
                    selectedColor = preset
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// Trailing Cancel and Create/Save controls supporting Esc and Return shortcuts.
    private var actionRow: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)

            Button("Cancel", role: .cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)

            Button(confirmTitle, action: submit)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(DesignTokens.Brand.adaptiveAccent)
                .disabled(trimmedName.isEmpty)
        }
        .controlSize(.regular)
    }

    /// Validates the entered title and delivers the result to the caller.
    private func submit() {
        /// Validated non-empty pinboard name.
        let validatedName = trimmedName
        guard !validatedName.isEmpty else { return }
        onSave(validatedName, selectedColor)
    }
}

/// Interactive circular swatch representing one `PinboardColor` preset inside the editor.
private struct PinboardColorSwatch: View {
    /// Preset color rendered by this button.
    let preset: PinboardColor
    /// Whether this swatch is currently chosen.
    let isSelected: Bool
    /// Active light or dark appearance used to resolve the swatch fill.
    let colorScheme: ColorScheme
    /// Action triggered when the swatch is clicked.
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        /// Resolved fill matching the active appearance.
        let fill = preset.color(for: colorScheme)

        Button(action: action) {
            ZStack {
                if isSelected {
                    Circle()
                        .strokeBorder(fill, lineWidth: DesignTokens.PinboardEditor.swatchSelectionRingWidth)
                        .frame(
                            width: DesignTokens.PinboardEditor.swatchSlotSize,
                            height: DesignTokens.PinboardEditor.swatchSlotSize
                        )
                }

                Circle()
                    .fill(fill)
                    .frame(
                        width: DesignTokens.PinboardEditor.swatchSize,
                        height: DesignTokens.PinboardEditor.swatchSize
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10),
                                lineWidth: 0.5
                            )
                    )
                    .scaleEffect(isHovered && !isSelected ? 1.1 : 1.0)
            }
            .frame(
                width: DesignTokens.PinboardEditor.swatchSlotSize,
                height: DesignTokens.PinboardEditor.swatchSlotSize
            )
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .animation(.easeInOut(duration: 0.14), value: isSelected)
        .help(preset.displayName)
        .accessibilityLabel(preset.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
