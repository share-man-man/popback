import AppKit
import SwiftUI

/// The horizontal card row shared by clipboard history and pinboards.
struct PanelCardGrid<Content: View>: View {
    /// Monotonic token snapping the backing `NSScrollView` to `x = 0` synchronously when incremented.
    var scrollResetGeneration: Int = 0
    /// Builds the cards at the size determined by the panel height.
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        GeometryReader { panel in
            // Measure against the whole row so showing the scroller preserves the card size.
            let height = max(
                panel.size.height - DesignTokens.Grid.topPadding - DesignTokens.Grid.bottomPadding,
                DesignTokens.Grid.minCardHeight
            )
            // Keep the cards in proportion when the panel resizes.
            let size = CGSize(width: height * DesignTokens.Grid.cardAspectRatio, height: height)

            ScrollView(.horizontal) {
                LazyHGrid(rows: [GridItem(.fixed(height))], spacing: DesignTokens.Grid.cardSpacing) {
                    content(size)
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
            }
            // Allow card shadows to extend above the row on hover and selection.
            .scrollClipDisabled()
        }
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
