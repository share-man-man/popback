// Shared horizontal card shelf with pure-SwiftUI scroll-departure detection and a flush left-edge return button.
import AppKit
import SwiftUI

/// Coordinate space of `PanelCardGrid`'s `ScrollView`, kept at file scope so the `@Sendable`
/// `onGeometryChange` transform closure never captures generic or `@MainActor` view types.
private let panelCardGridScrollSpace = "popbackPanelCardGridScrollSpace"

/// Invisible leading anchor pinned at `x = 0` (outside horizontal card padding) for smooth scroll-to-start.
private let panelCardGridLeadingAnchorID = "popbackPanelCardGridLeadingAnchor"

/// The horizontal card row shared by clipboard history and pinboards.
struct PanelCardGrid<Content: View>: View {
    /// Monotonic token snapping the backing `NSScrollView` to `x = 0` synchronously when incremented.
    var scrollResetGeneration: Int = 0
    /// Optional callback invoked when the user clicks the flush left-edge "Scroll to Start" button.
    var onScrollToLeading: (() -> Void)? = nil
    /// Builds the cards at the size determined by the panel height, sharing the active `ScrollViewProxy`.
    @ViewBuilder let content: (CGSize, ScrollViewProxy) -> Content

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
                            content(size, proxy)
                        }
                        .background {
                            EnclosingScrollOriginResetBridge(resetGeneration: scrollResetGeneration)
                        }
                        .frame(height: height)
                        .padding(.horizontal, DesignTokens.Grid.horizontalPadding)
                        .padding(.top, DesignTokens.Grid.topPadding)
                        // Center short rows horizontally and pin cards to the top. The flexible
                        // space below them absorbs the native scroller when it is always visible.
                        .frame(minWidth: panel.size.width, minHeight: 0, maxHeight: .infinity, alignment: .top)
                        .overlay(alignment: .topLeading) {
                            Color.clear
                                .frame(width: 1, height: 1)
                                .id(panelCardGridLeadingAnchorID)
                                .allowsHitTesting(false)
                        }
                        .onGeometryChange(for: Bool.self) { geometry in
                            DesignTokens.Grid.isScrolledPastLeading(
                                contentMinX: geometry.frame(in: .named(panelCardGridScrollSpace)).minX
                            )
                        } action: { isAwayFromLeading in
                            isScrolledPastLeading = isAwayFromLeading
                        }
                    }
                    .coordinateSpace(.named(panelCardGridScrollSpace))
                    // Allow card shadows to extend above the row on hover and selection.
                    .scrollClipDisabled()

                    if isScrolledPastLeading {
                        LeadingEdgeScrollTab {
                            onScrollToLeading?()
                            withAnimation(.easeOut(duration: 0.22)) {
                                proxy.scrollTo(panelCardGridLeadingAnchorID, anchor: .leading)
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

/// Persistent zero-size AppKit probe inside `ScrollView(.horizontal)` content (never unmounted by `LazyHGrid`)
/// that snaps `enclosingScrollView` back to `x = 0` synchronously before the panel's first frame flushes.
private struct EnclosingScrollOriginResetBridge: NSViewRepresentable {
    /// Monotonic token incremented whenever the shelf must snap back to its leading edge.
    let resetGeneration: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(appliedGeneration: resetGeneration)
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard context.coordinator.appliedGeneration != resetGeneration else { return }
        context.coordinator.appliedGeneration = resetGeneration
        if let scrollView = nsView.enclosingScrollView {
            HistoryScrollResetTracker.snapToLeadingEdge(scrollView)
        }
    }

    final class Coordinator {
        /// Last generation applied to the enclosing `NSScrollView`.
        var appliedGeneration: Int

        init(appliedGeneration: Int) {
            self.appliedGeneration = appliedGeneration
        }
    }
}
