import AppKit
import CoreGraphics
import SwiftUI

/// Dedicated compact inspector previewer for color clips showing a swatch and copyable HEX/RGB/HSL/HSB values.
@MainActor
struct ColorClipPreviewer: ClipPreviewer {
    /// Canonical previewer identifier.
    let id: ClipPreviewerID = .color

    /// Matches color clips carrying a valid 6-digit hexadecimal color string.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        guard item.contentType == .color, let text = item.textContent else { return false }
        return ColorRepresentation(hexString: text) != nil
    }

    /// Uses a compact jewel-box proportion sized specifically for swatch inspection.
    /// - Parameters:
    ///   - item: Color clipboard item.
    ///   - session: Active Quick Look session.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        /// Compact color inspector dimensions clamped to available screen space.
        let target = DesignTokens.QuickLook.colorPreferredSize
        return CGSize(
            width: min(target.width, maxSize.width),
            height: min(target.height, maxSize.height)
        )
    }

    /// Displays HEX and RGB summary in the footer.
    /// - Parameters:
    ///   - item: Color clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        guard let text = item.textContent, let rep = ColorRepresentation(hexString: text) else {
            return item.textContent ?? String(localized: "Color")
        }
        return "\(rep.hex) · \(rep.rgbString)"
    }

    /// Builds the swatch and copyable format inspector body.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        AnyView(ColorClipPreviewBody(item: context.item))
    }
}

/// Interactive color swatch view displaying HEX, RGB, HSL, and HSB with one-click copy buttons.
private struct ColorClipPreviewBody: View {
    /// Color clipboard item.
    let item: ClipboardItem
    /// Label of the format row most recently copied, cleared after a brief confirmation delay.
    @State private var copiedFormatLabel: String?

    var body: some View {
        if let hex = item.textContent, let rep = ColorRepresentation(hexString: hex) {
            /// Rendered SwiftUI fill matching the parsed sRGB color.
            let swatchColor = Color(
                red: Double(rep.red) / 255.0,
                green: Double(rep.green) / 255.0,
                blue: Double(rep.blue) / 255.0
            )
            /// High-contrast foreground color chosen by WCAG relative luminance.
            let badgeForeground: Color = rep.prefersDarkForeground ? Color.black.opacity(0.82) : Color.white.opacity(0.95)
            /// Copyable color value rows presented below the swatch.
            let formatRows: [(label: String, value: String)] = [
                ("HEX", rep.hex),
                ("RGB", rep.rgbString),
                ("HSL", rep.hslString),
                ("HSB", rep.hsbString),
            ]

            VStack(spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(swatchColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                        )

                    Text(verbatim: rep.hex)
                        .font(.system(size: 16, weight: .bold, design: .monospaced))
                        .foregroundStyle(badgeForeground)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 112, maxHeight: .infinity)

                VStack(spacing: 6) {
                    ForEach(formatRows, id: \.label) { row in
                        colorFormatRow(label: row.label, value: row.value)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            PreviewPlaceholderView(systemImage: "paintpalette", title: "Color")
        }
    }

    /// Renders a single copyable color format row (e.g., `RGB` -> `rgb(22, 132, 133)`).
    /// - Parameters:
    ///   - label: Short format label (`HEX`, `RGB`, `HSL`, `HSB`).
    ///   - value: Copy-ready formatted string.
    private func colorFormatRow(label: String, value: String) -> some View {
        /// Whether this row was just copied by the user.
        let isCopied = copiedFormatLabel == label

        return HStack(spacing: 10) {
            Text(verbatim: label)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)

            Text(verbatim: value)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .textSelection(.enabled)

            Spacer(minLength: 6)

            Button {
                QuickLookClipboardHelper.copyText(value)
                copiedFormatLabel = label
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1200))
                    if copiedFormatLabel == label {
                        copiedFormatLabel = nil
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                    Text(isCopied ? "Copied" : "Copy")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(isCopied ? DesignTokens.Brand.darkModeAccent : .secondary)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
