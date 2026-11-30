import AppKit
import SwiftUI

/// Curated preset colors identifying pinboard dots across the navigation bar,
/// editor popover, and card menus.
enum PinboardColor: String, CaseIterable, Codable, Sendable, Identifiable {
    case terracotta
    case amber
    case coral
    case rose
    case purple
    case blue
    case teal
    case green
    case graphite

    /// Default fallback used for legacy pinboards without a persisted color or
    /// users preferring a neutral dot.
    static let defaultColor: PinboardColor = .graphite

    /// Non-neutral presets cycled automatically when creating new pinboards so
    /// adjacent tabs stay visually distinct out of the box.
    static let vibrantCases: [PinboardColor] = [
        .terracotta,
        .amber,
        .coral,
        .rose,
        .purple,
        .blue,
        .teal,
        .green,
    ]

    /// Stable identifier matching the persisted SwiftData/backup token.
    var id: String { rawValue }

    /// Localized color label used in accessibility descriptions, tooltips, and menus.
    var displayName: String {
        switch self {
        case .terracotta: String(localized: "Terracotta")
        case .amber: String(localized: "Amber")
        case .coral: String(localized: "Coral")
        case .rose: String(localized: "Rose")
        case .purple: String(localized: "Purple")
        case .blue: String(localized: "Blue")
        case .teal: String(localized: "Teal")
        case .green: String(localized: "Green")
        case .graphite: String(localized: "Graphite")
        }
    }

    /// Resolves a stored token string to a valid preset, falling back to `.defaultColor`
    /// for `nil` or unrecognized tokens from newer versions.
    /// - Parameter rawValue: Persisted `Pinboard.colorName` value.
    /// - Returns: Matching `PinboardColor` preset or `.defaultColor`.
    static func resolve(_ rawValue: String?) -> PinboardColor {
        guard let rawValue else { return defaultColor }
        return PinboardColor(rawValue: rawValue) ?? defaultColor
    }

    /// Selects the next recommended preset for a newly created pinboard by preferring
    /// unused vibrant colors first, then the least-used vibrant color in palette order.
    /// - Parameter existing: Colors currently assigned to existing pinboards.
    /// - Returns: Recommended `PinboardColor` from `vibrantCases`.
    static func nextSuggested(avoiding existing: [PinboardColor]) -> PinboardColor {
        /// Count how many existing boards already use each vibrant preset.
        var usageCounts: [PinboardColor: Int] = [:]
        for color in existing {
            usageCounts[color, default: 0] += 1
        }
        // Pick the vibrant preset with the smallest current usage count, preserving palette order on ties.
        return vibrantCases.min { lhs, rhs in
            usageCounts[lhs, default: 0] < usageCounts[rhs, default: 0]
        } ?? .terracotta
    }

    /// Whether this preset carries a chromatic tint rather than the neutral default.
    var isVibrant: Bool { self != .graphite }

    /// sRGB components tuned separately for light and dark frosted glass surfaces.
    private var srgbPair: (light: (r: Double, g: Double, b: Double), dark: (r: Double, g: Double, b: Double)) {
        switch self {
        case .terracotta:
            return ((0.918, 0.384, 0.094), (0.976, 0.525, 0.212))
        case .amber:
            return ((0.835, 0.545, 0.110), (0.955, 0.695, 0.245))
        case .coral:
            return ((0.835, 0.310, 0.275), (0.955, 0.445, 0.405))
        case .rose:
            return ((0.755, 0.340, 0.485), (0.910, 0.485, 0.630))
        case .purple:
            return ((0.555, 0.395, 0.745), (0.710, 0.560, 0.905))
        case .blue:
            return ((0.245, 0.495, 0.785), (0.395, 0.655, 0.945))
        case .teal:
            return ((0.155, 0.555, 0.515), (0.285, 0.725, 0.680))
        case .green:
            return ((0.255, 0.585, 0.345), (0.395, 0.755, 0.495))
        case .graphite:
            return ((0.525, 0.495, 0.465), (0.655, 0.625, 0.595))
        }
    }

    /// SwiftUI fill color adapted for the active light or dark appearance.
    /// - Parameter colorScheme: Active appearance of the hosting view.
    /// - Returns: Appearance-appropriate `Color`.
    func color(for colorScheme: ColorScheme) -> Color {
        /// Selected light or dark sRGB channel tuple.
        let channels = colorScheme == .dark ? srgbPair.dark : srgbPair.light
        return Color(red: channels.r, green: channels.g, blue: channels.b)
    }

    /// Dynamic `NSColor` adapting automatically when drawn inside menus or AppKit views.
    var adaptiveNSColor: NSColor {
        /// Captured light/dark RGB tuples safe to read from the drawing closure.
        let pair = srgbPair
        return NSColor(name: nil) { appearance in
            /// Whether the menu or view is currently rendering in dark mode.
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            /// Resolved RGB channels for the active appearance.
            let channels = isDark ? pair.dark : pair.light
            return NSColor(srgbRed: channels.r, green: channels.g, blue: channels.b, alpha: 1.0)
        }
    }

    /// Background fill for an active pinboard tab in the navigation bar.
    /// Neutral `.graphite` preserves the standard system neutral fill; vibrant colors
    /// apply a subtle translucent tint.
    /// - Parameter colorScheme: Active light or dark appearance.
    /// - Returns: Tab capsule fill `Color`.
    func tabSelectedBackground(for colorScheme: ColorScheme) -> Color {
        guard isVibrant else {
            return DesignTokens.Nav.activeBackground(for: colorScheme)
        }
        /// Subtle tint opacity keeping frosted glass readability intact.
        let opacity = colorScheme == .dark
            ? DesignTokens.Nav.coloredTabActiveOpacityDark
            : DesignTokens.Nav.coloredTabActiveOpacityLight
        return color(for: colorScheme).opacity(opacity)
    }

    /// Background fill shown while a clip is dragged over this pinboard tab.
    /// - Parameter colorScheme: Active light or dark appearance.
    /// - Returns: Translucent highlight fill matching this preset (or brand accent for neutral).
    func tabDropBackground(for colorScheme: ColorScheme) -> Color {
        /// Accent hue representing the drop target.
        let base = isVibrant ? color(for: colorScheme) : DesignTokens.Brand.accent(for: colorScheme)
        /// Higher opacity in dark mode so the drop target remains unmistakable.
        let opacity = colorScheme == .dark ? 0.24 : 0.16
        return base.opacity(opacity)
    }

    /// Border color shown while a clip is dragged over this pinboard tab.
    /// - Parameter colorScheme: Active light or dark appearance.
    /// - Returns: Translucent stroke matching this preset (or brand accent for neutral).
    func tabDropBorder(for colorScheme: ColorScheme) -> Color {
        /// Accent hue representing the drop target.
        let base = isVibrant ? color(for: colorScheme) : DesignTokens.Brand.accent(for: colorScheme)
        return base.opacity(0.7)
    }

    /// Renders an appearance-aware circular dot icon for SwiftUI `Menu` and `NSMenu` items.
    /// - Parameters:
    ///   - diameter: Visible dot diameter in points.
    ///   - canvasSize: Square image canvas in points so dots align cleanly with menu icons.
    /// - Returns: Non-template `NSImage` drawing the preset dot in the active appearance.
    @MainActor
    func menuDotImage(
        diameter: CGFloat = DesignTokens.Nav.dotSize,
        canvasSize: CGFloat = DesignTokens.Nav.menuDotCanvasSize
    ) -> NSImage {
        /// Dynamic AppKit color resolved at draw time for light or dark menus.
        let fillColor = adaptiveNSColor
        /// Image drawn dynamically so appearance changes update without cache invalidation.
        let image = NSImage(size: NSSize(width: canvasSize, height: canvasSize), flipped: false) { rect in
            /// Centered bounding square for the circular dot.
            let dotRect = NSRect(
                x: (rect.width - diameter) / 2,
                y: (rect.height - diameter) / 2,
                width: diameter,
                height: diameter
            )
            /// Circular Bezier path for the swatch.
            let path = NSBezierPath(ovalIn: dotRect)
            fillColor.setFill()
            path.fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}
