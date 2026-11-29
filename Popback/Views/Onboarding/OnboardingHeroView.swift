// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

/// Neutral macOS backdrop used behind compact onboarding headers.
struct OnboardingHeaderBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        DesignTokens.Onboarding.headerBackdrop(for: colorScheme)
    }
}

/// App icon view loaded directly from the bundle catalog to avoid stale IconServices cache.
struct OnboardingAppIcon: View {
    /// Width and height of the rendered icon.
    let size: CGFloat
    /// Subtle neutral shadow radius beneath the icon.
    var shadowRadius: CGFloat = 10

    var body: some View {
        /// Bundle app icon image with a fallback to `NSApp.applicationIconImage`.
        let image = Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage ?? NSImage()
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.14), radius: shadowRadius, y: shadowRadius * 0.45)
    }
}

/// Restrained monochrome + single-accent completion emblem for the final onboarding step.
struct OnboardingCompletionEmblem: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Circle()
                .fill(DesignTokens.Onboarding.iconTileFill(for: colorScheme))
                .frame(width: 72, height: 72)
            Circle()
                .fill(DesignTokens.Onboarding.accent)
                .frame(width: 54, height: 54)
                .shadow(color: DesignTokens.Onboarding.accent.opacity(0.22), radius: 10, y: 4)
            Image(systemName: "checkmark")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
        }
    }
}
