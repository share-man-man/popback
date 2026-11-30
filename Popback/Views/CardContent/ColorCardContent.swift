import AppKit
import SwiftUI

/// Framed Pantone-style color chip displayed inside a color clipboard card.
struct ColorCardContent: View {
    /// Clipboard item storing the copied hex color string.
    let item: ClipboardItem
    @Environment(\.colorScheme) private var colorScheme

    /// Raw hexadecimal string stored on `item`.
    private var hexString: String {
        item.textContent ?? "#000000"
    }

    /// Parsed color components providing RGB values and luminance contrast metadata.
    private var representation: ColorRepresentation? {
        ColorRepresentation(hexString: hexString)
    }

    /// SwiftUI fill color resolved from `hexString`.
    private var swatchColor: Color {
        Color(nsColor: NSColor.fromHex(hexString) ?? .black)
    }

    /// Subtle hairline border ensuring very light or very dark swatches stay distinct against the card canvas.
    private var swatchBorderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.10)
    }

    var body: some View {
        VStack(spacing: DesignTokens.ColorCard.captionSpacing) {
            // Framed color swatch inset cleanly inside the card's warm-ivory or dark surface.
            RoundedRectangle(cornerRadius: DesignTokens.ColorCard.swatchCornerRadius, style: .continuous)
                .fill(swatchColor)
                .overlay(
                    // Subtle top-to-bottom sheen giving flat colors refined tactile depth without distorting hue.
                    LinearGradient(
                        colors: [Color.white.opacity(0.12), Color.clear, Color.black.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.ColorCard.swatchCornerRadius, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.ColorCard.swatchCornerRadius, style: .continuous)
                        .strokeBorder(swatchBorderColor, lineWidth: DesignTokens.ColorCard.swatchBorderWidth)
                )
                .shadow(
                    color: swatchColor.opacity(DesignTokens.ColorCard.swatchShadowOpacity),
                    radius: DesignTokens.ColorCard.swatchShadowRadius,
                    y: DesignTokens.ColorCard.swatchShadowY
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let representation {
                Text(verbatim: representation.rgbString)
                    .font(DesignTokens.ColorCard.rgbFont)
                    .foregroundStyle(DesignTokens.Footer.textColor(for: colorScheme))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
