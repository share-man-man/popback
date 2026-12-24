// Shared horizontal card shelf with pure-SwiftUI scroll-departure detection and leading-edge reset.
import SwiftUI

/// Coordinate space of `PanelCardGrid`'s `ScrollView`, kept at file scope so the `@Sendable`
/// `onGeometryChange` transform closure never captures generic or `@MainActor` view types.
private let panelCardGridScrollSpace = "popbackPanelCardGridScrollSpace"

/// The horizontal card row shared by clipboard history and pinboards.
struct PanelCardGrid<Content: View, Observer: View>: View {
    /// Monotonic token recreating the `ScrollView` cleanly at `x = 0` when new copies arrived while closed.
    var scrollResetGeneration: Int = 0
    /// Identifier of the first card in `LazyHGrid`, targeted by the smooth "Scroll to Start" edge button.
    var leadingItemID: AnyHashable? = nil
    /// Optional callback invoked when the user clicks the flush left-edge "Scroll to Start" button.
    var onScrollToLeading: (() -> Void)? = nil
    /// Builds the cards directly inside `LazyHGrid` (must remain an unwrapped `ForEach` so lazy virtualization stays intact).
    @ViewBuilder let content: (CGSize) -> Content
    /// Zero-size scroll observer placed outside `LazyHGrid` with access to the enclosing `ScrollViewProxy`.
    @ViewBuilder let scrollObserver: (ScrollViewProxy) -> Observer

    /// Flips only when `contentMinX` crosses `-scrollToLeadingThreshold` (zero redraws mid-scroll).
    @State private var isScrolledPastLeading = false

    var body: some View {
        GeometryReader { panel in
            // Measure against the whole row so showing the scroller preserves the card size.
            /// Card height filling the vertical band between `topPadding` and `bottomPadding`.
            let height = max(
                panel.size.height - DesignTokens.Grid.topPadding - DesignTokens.Grid.bottomPadding,
                DesignTokens.Grid.minCardHeight
            )
            // Keep the cards in proportion when the panel resizes.
            /// Computed card dimensions for this panel height.
            let size = CGSize(width: height * DesignTokens.Grid.cardAspectRatio, height: height)
            /// Vertical center of the visible card row so the edge semicircle sits cleanly at card mid-height.
            let cardCenterY = DesignTokens.Grid.topPadding + height / 2

            ScrollViewReader { proxy in
                ZStack(alignment: .topLeading) {
                    ScrollView(.horizontal) {
                        LazyHGrid(rows: [GridItem(.fixed(height))], spacing: DesignTokens.Grid.cardSpacing) {
                            content(size)
                        }
                        .frame(height: height)
                        .padding(.horizontal, DesignTokens.Grid.horizontalPadding)
                        .padding(.top, DesignTokens.Grid.topPadding)
                        // Center short rows horizontally and pin cards to the top. The flexible
                        // space below them absorbs the native scroller when it is always visible.
                        .frame(minWidth: panel.size.width, minHeight: 0, maxHeight: .infinity, alignment: .top)
                        .onGeometryChange(for: Bool.self) { geometry in
                            DesignTokens.Grid.isScrolledPastLeading(
                                contentMinX: geometry.frame(in: .named(panelCardGridScrollSpace)).minX
                            )
                        } action: { isAwayFromLeading in
                            isScrolledPastLeading = isAwayFromLeading
                        }
                    }
                    // Advancing `scrollResetGeneration` mounts a fresh `ScrollView` natively at `x = 0` with zero animation
                    // or momentum carry-over, while leaving the existing instance untouched when no new copies arrived.
                    .id(scrollResetGeneration)
                    .coordinateSpace(.named(panelCardGridScrollSpace))
                    // Allow card shadows to extend above the row on hover and selection.
                    .scrollClipDisabled()
                    .onChange(of: scrollResetGeneration) { _, _ in
                        isScrolledPastLeading = false
                    }

                    scrollObserver(proxy)

                    if isScrolledPastLeading, let leadingItemID {
                        LeadingEdgeScrollTab {
                            onScrollToLeading?()
                            // Centering the first card clamps naturally against `x = 0`, preserving `horizontalPadding`.
                            withAnimation(.easeOut(duration: 0.22)) {
                                proxy.scrollTo(leadingItemID, anchor: .center)
                            }
                        }
                        .offset(y: cardCenterY - DesignTokens.Grid.leadingScrollTabRadius)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        .zIndex(2)
                    }
                }
                .animation(.easeOut(duration: 0.16), value: isScrolledPastLeading)
            }
        }
    }
}

/// Flush left-edge semicircular tab (`UnevenRoundedRectangle`) showing a left chevron when scrolled right.
private struct LeadingEdgeScrollTab: View {
    /// Action scrolling the card shelf back to its leading edge.
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    /// Semicircle radius defining height (`radius * 2`) and base width (`radius`).
    private var radius: CGFloat { DesignTokens.Grid.leadingScrollTabRadius }

    /// Current tab width, subtly extending outward on pointer hover.
    private var currentWidth: CGFloat {
        radius + (isHovered ? DesignTokens.Grid.leadingScrollTabHoverOutset : 0)
    }

    /// Flush-left, semicircular-right shape.
    private var tabShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: radius,
            topTrailingRadius: radius,
            style: .continuous
        )
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Image(systemName: "chevron.left")
                    .font(.system(size: DesignTokens.Grid.leadingScrollTabIconSize, weight: .bold))
                    .foregroundStyle(
                        isHovered
                            ? DesignTokens.Brand.accent(for: colorScheme)
                            : DesignTokens.Nav.activeTextColor(for: colorScheme).opacity(0.78)
                    )
                    .padding(.trailing, 5)
            }
            .frame(width: currentWidth, height: radius * 2)
            .background(.ultraThinMaterial, in: tabShape)
            .background(
                (colorScheme == .dark
                    ? Color.white.opacity(isHovered ? 0.10 : 0.05)
                    : Color.white.opacity(isHovered ? 0.72 : 0.48)),
                in: tabShape
            )
            // Inset leading by -1pt and clip to `tabShape` so the border traces only the curved right rim,
            // leaving the left edge seamlessly flush against the panel border.
            .overlay {
                tabShape
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12),
                        lineWidth: 0.75
                    )
                    .padding(.leading, -1)
            }
            .clipShape(tabShape)
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.28 : 0.12),
                radius: isHovered ? 6 : 4,
                x: 1,
                y: 1
            )
            .contentShape(tabShape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .help(String(localized: "Scroll to Start"))
        .accessibilityLabel(Text("Scroll to Start"))
    }
}
