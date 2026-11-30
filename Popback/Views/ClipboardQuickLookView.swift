import AppKit
import SwiftUI

/// Anchored Quick Look popover displaying the specialized `ClipPreviewer` (or fallback previewer)
/// directly above the selected card in the history/pinboard shelf.
struct ClipboardQuickLookView: View {
    /// Active Quick Look session owning the current item, window frames, zoom, and file selection.
    @Bindable var session: QuickLookSession
    /// Previewer registry resolving specialized card previewers with a default fallback.
    let registry: ClipPreviewerRegistry
    /// Renders the full-screen spotlight backdrop and card-anchored popover when `true`,
    /// or the standalone embedded card surface when `false` (used by screenshot rendering).
    let showsBackdrop: Bool
    /// Dismisses Quick Look.
    let onClose: () -> Void
    /// Pastes the provided clipboard item.
    let onPaste: (ClipboardItem) -> Void
    /// Switches Quick Look directly to another visible card clicked in the shelf below.
    let onSelectItem: ((ClipboardItem) -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppState.self) private var appState

    /// Initializes an anchored or embedded Quick Look view backed by `session`.
    /// - Parameters:
    ///   - session: Live Quick Look session tracking the active clip and geometry.
    ///   - registry: Previewer registry; defaults to `ClipPreviewerRegistry.shared`.
    ///   - showsBackdrop: Whether to render the spotlight scrim and card-anchored bubble pointer.
    ///   - onClose: Dismissal callback.
    ///   - onPaste: Paste callback receiving the active clipboard item.
    ///   - onSelectItem: Optional callback invoked when the user clicks a different visible card in the shelf.
    init(
        session: QuickLookSession,
        registry: ClipPreviewerRegistry = .shared,
        showsBackdrop: Bool = true,
        onClose: @escaping () -> Void,
        onPaste: @escaping (ClipboardItem) -> Void,
        onSelectItem: ((ClipboardItem) -> Void)? = nil
    ) {
        self.session = session
        self.registry = registry
        self.showsBackdrop = showsBackdrop
        self.onClose = onClose
        self.onPaste = onPaste
        self.onSelectItem = onSelectItem
    }

    /// Whether the currently previewed clip is in inline text-editing mode.
    private var isEditing: Bool {
        appState.editingClipID == session.item.id
    }

    var body: some View {
        /// Specialized previewer matched for `session.item`, or `defaultPreviewer` as fallback.
        let previewer = registry.previewer(for: session.item)
        /// Context passed to the resolved previewer for toolbar accessories and body rendering.
        let context = ClipPreviewContext(
            item: session.item,
            session: session,
            appState: appState,
            onClose: onClose,
            onPaste: { onPaste(session.item) }
        )

        Group {
            if showsBackdrop {
                anchoredOverlay(previewer: previewer, context: context)
            } else {
                quickLookCardSurface(previewer: previewer, context: context)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(DesignTokens.QuickLook.standaloneSurfaceBackground)
                    .background(bubbleTint)
                    .environment(\.colorScheme, .dark)
            }
        }
    }

    /// Full-screen overlay anchoring the popover directly above the active card with a spotlight cutout.
    /// - Parameters:
    ///   - previewer: Resolved previewer for `session.item`.
    ///   - context: Active preview context.
    private func anchoredOverlay(previewer: any ClipPreviewer, context: ClipPreviewContext) -> some View {
        GeometryReader { geo in
            /// Effective screen frame used for AppKit-to-SwiftUI coordinate conversion.
            let screenFrame = session.screenFrame.width > 0
                ? session.screenFrame
                : CGRect(origin: .zero, size: geo.size)
            /// Visible history panel rectangle in overlay top-down coordinates.
            let panelRect = QuickLookPlacement.panelRectInOverlay(
                visiblePanelFrame: session.visiblePanelFrame,
                screenFrame: screenFrame
            )
            /// Live card frames for the currently active tab.
            let tabFrames = appState.cardAnchors.frames(in: appState.selectedTab)
            /// Overlay rectangle of the currently previewed card, if visible on screen.
            let cardRect = tabFrames[session.item.id].map {
                QuickLookPlacement.cardRectInOverlay(cardFrameInPanel: $0, panelRect: panelRect)
            }
            /// Maximum bubble dimensions available above the card/panel.
            let maxSize = QuickLookPlacement.maxBubbleSize(
                canvasSize: geo.size,
                panelRect: panelRect,
                cardRect: cardRect
            )
            /// Preferred size requested by the resolved specialized or fallback previewer.
            let preferred = previewer.preferredSize(for: session.item, session: session, maxSize: maxSize)
            /// Final anchored geometry for the popover, sliding pointer, and card spotlight.
            let placement = QuickLookPlacement.compute(
                canvasSize: geo.size,
                panelRect: panelRect,
                cardRect: cardRect,
                preferredSize: preferred
            )
            /// Unified continuous bubble-plus-pointer shape eliminating border seams.
            let bubbleShape = PopoverBubbleShape(
                cornerRadius: DesignTokens.QuickLook.cornerRadius,
                pointerCenterX: placement.pointerCenterX,
                pointerWidth: DesignTokens.QuickLook.pointerWidth,
                pointerHeight: placement.showsPointer ? DesignTokens.QuickLook.pointerHeight : 0,
                pointerTipRadius: DesignTokens.QuickLook.pointerTipRadius
            )
            /// Bounding rectangle enclosing the bubble body and downward pointer.
            let totalFrame = placement.totalFrame

            ZStack(alignment: .topLeading) {
                // Dimmed scrim with a crisp spotlight cutout around the previewed card.
                SpotlightBackdropShape(
                    spotlightRect: placement.spotlightRect,
                    cornerRadius: DesignTokens.Card.cornerRadius + 1
                )
                .fill(
                    Color.black.opacity(
                        colorScheme == .dark
                            ? DesignTokens.QuickLook.backdropOpacityDark
                            : DesignTokens.QuickLook.backdropOpacityLight
                    ),
                    style: FillStyle(eoFill: true)
                )
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { location in
                    handleBackdropTap(at: location, tabFrames: tabFrames, panelRect: panelRect)
                }

                // Anchored popover bubble hovering right above the active card.
                VStack(spacing: 0) {
                    quickLookCardSurface(previewer: previewer, context: context)
                        .frame(width: placement.bubbleFrame.width, height: placement.bubbleFrame.height)

                    if placement.showsPointer {
                        Color.clear
                            .frame(height: DesignTokens.QuickLook.pointerHeight)
                    }
                }
                .frame(width: totalFrame.width, height: totalFrame.height)
                .background {
                    // Absorb clicks on empty bubble padding so they never dismiss Quick Look.
                    Color.clear
                        .background(.regularMaterial)
                        .background(bubbleTint)
                        .contentShape(bubbleShape)
                        .onTapGesture {}
                }
                .clipShape(bubbleShape)
                .overlay(
                    bubbleShape.stroke(borderColor, lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.28), radius: 26, y: 10)
                .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                .environment(\.colorScheme, .dark)
                .position(x: totalFrame.midX, y: totalFrame.midY)
                .animation(
                    .easeOut(duration: DesignTokens.QuickLook.anchorTransitionDuration),
                    value: placement
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// Handles taps outside the preview bubble: clicking another visible card switches the preview,
    /// while clicking anywhere else (or the currently previewed card) dismisses Quick Look.
    /// - Parameters:
    ///   - location: Tap point in overlay top-down coordinates.
    ///   - tabFrames: Live card frames for the active tab in panel coordinates.
    ///   - panelRect: Visible history panel rectangle in overlay coordinates.
    private func handleBackdropTap(
        at location: CGPoint,
        tabFrames: [UUID: CGRect],
        panelRect: CGRect
    ) {
        if let onSelectItem,
           let tappedID = QuickLookPlacement.hitTestCard(
               at: location,
               cardFramesInPanel: tabFrames,
               panelRect: panelRect
           ),
           tappedID != session.item.id,
           let tappedItem = appState.currentFilteredItems.first(where: { $0.id == tappedID }) {
            onSelectItem(tappedItem)
            return
        }
        onClose()
    }

    /// Shared toolbar, previewer body, and metadata footer hosted inside the Quick Look surface.
    /// - Parameters:
    ///   - previewer: Resolved `ClipPreviewer` for `session.item`.
    ///   - context: Active preview context.
    private func quickLookCardSurface(
        previewer: any ClipPreviewer,
        context: ClipPreviewContext
    ) -> some View {
        VStack(spacing: 0) {
            toolbar(previewer: previewer, context: context)
            Divider().opacity(0.35)
            previewer.makeContentView(context: context)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(contentBackground)
            Divider().opacity(0.35)
            footer(previewer: previewer)
        }
    }

    /// Top preview toolbar hosting close button, type badge, source app, previewer accessories, and Paste action.
    /// - Parameters:
    ///   - previewer: Resolved `ClipPreviewer` for `session.item`.
    ///   - context: Active preview context.
    private func toolbar(previewer: any ClipPreviewer, context: ClipPreviewContext) -> some View {
        /// Active clipboard item.
        let item = session.item
        /// Header colors shared with the card shelf.
        let colors = appState.cardColors.header(for: item.contentType, itemColor: item.textContent)
        /// Custom user-configured accent receives a pill badge to guarantee legibility.
        let isCustom = appState.cardColors[item.contentType] != nil

        return HStack(spacing: 10) {
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary.opacity(0.75))
            }
            .buttonStyle(.plain)
            .help("Close")

            HStack(spacing: 6) {
                Image(systemName: previewer.typeSystemImage(for: item))
                    .font(.system(size: 12, weight: .semibold))
                Text(item.userTitle ?? previewer.typeTitle(for: item))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isCustom ? colors.foreground : colors.background)
            .padding(.horizontal, isCustom ? 7 : 0)
            .padding(.vertical, isCustom ? 3 : 0)
            .background(isCustom ? colors.background : .clear, in: Capsule())

            if let appName = item.sourceAppName {
                Text("·")
                    .foregroundStyle(.quaternary)

                if let bundleId = item.sourceAppBundleId {
                    Image(nsImage: AppIconProvider.icon(for: bundleId, size: 18))
                        .resizable()
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }

                Text(appName)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if let bundleId = item.sourceAppBundleId {
                Image(nsImage: AppIconProvider.icon(for: bundleId, size: 18))
                    .resizable()
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }

            Spacer(minLength: 8)

            if let accessory = previewer.makeToolbarAccessory(context: context) {
                accessory
            }

            if !isEditing {
                Button {
                    onPaste(item)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 11, weight: .medium))
                        Text("Paste")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(DesignTokens.Brand.darkModeAccent.opacity(0.16))
                    .foregroundStyle(DesignTokens.Brand.darkModeAccent)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: DesignTokens.QuickLook.toolbarHeight)
    }

    /// Bottom metadata bar showing previewer-specific facts, relative copy time, and resolved type title.
    /// - Parameter previewer: Resolved `ClipPreviewer` for `session.item`.
    private func footer(previewer: any ClipPreviewer) -> some View {
        /// Active clipboard item.
        let item = session.item

        return HStack(spacing: 8) {
            if isEditing {
                Text("Editing. \u{2318}S saves, Esc cancels. The change shows everywhere this clip is pinned.")
                    .lineLimit(1)
            } else {
                Text(previewer.footerMetadata(for: item, session: session))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text("·")
                    .foregroundStyle(.quaternary)

                Text(RelativeTimeFormatter.string(for: item.copiedAt))
                    .fixedSize()

                Spacer(minLength: 8)

                Text(previewer.typeTitle(for: item))
                    .fixedSize()
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: DesignTokens.QuickLook.footerHeight)
    }

    /// Hairline stroke framing the popover perimeter.
    private var borderColor: Color {
        Color.white.opacity(colorScheme == .dark ? 0.13 : 0.12)
    }

    /// Subtle dark backdrop under the preview body inside the bubble.
    private var contentBackground: Color {
        colorScheme == .dark ? Color.black.opacity(0.10) : Color.black.opacity(0.18)
    }

    /// Dark frosted glass tint harmonizing the Quick Look bubble across light and dark desktops.
    private var bubbleTint: Color {
        colorScheme == .dark ? Color.black.opacity(0.12) : Color.black.opacity(0.30)
    }
}

/// Full-screen scrim shape with a rounded rectangular cutout spotlighting the anchored card.
private struct SpotlightBackdropShape: Shape {
    /// Visible rectangle of the anchored card left un-dimmed, or `nil` when no card anchor exists.
    let spotlightRect: CGRect?
    /// Corner radius matching the card's rounded border.
    let cornerRadius: CGFloat

    /// Builds an even-odd path spanning `rect` minus `spotlightRect`.
    /// - Parameter rect: Full overlay rectangle.
    func path(in rect: CGRect) -> Path {
        /// Outer path covering the entire screen overlay.
        var path = Path(rect)
        if let spotlight = spotlightRect {
            /// Slightly expanded cutout so the card's selection ring stays completely bright.
            let expanded = spotlight.insetBy(dx: -1.5, dy: -1.5)
            path.addRoundedRect(in: expanded, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
        }
        return path
    }
}

/// Unified popover bubble shape combining a rounded rectangle and an optional downward sliding pointer
/// into a single continuous path with zero stroke seam.
private struct PopoverBubbleShape: Shape {
    /// Corner radius of the bubble rectangle.
    var cornerRadius: CGFloat
    /// Horizontal center of the downward pointer measured from `rect.minX`.
    var pointerCenterX: CGFloat
    /// Width of the pointer triangle base.
    var pointerWidth: CGFloat
    /// Height of the downward pointer (`0` omits the pointer cleanly).
    var pointerHeight: CGFloat
    /// Subtle rounding applied at the tip of the pointer.
    var pointerTipRadius: CGFloat

    /// Animates the sliding pointer position smoothly when switching between cards.
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(pointerCenterX, pointerHeight) }
        set {
            pointerCenterX = newValue.first
            pointerHeight = newValue.second
        }
    }

    /// Traces the continuous perimeter of the bubble body and its downward pointer.
    /// - Parameter rect: Total bounding rectangle enclosing body and pointer.
    func path(in rect: CGRect) -> Path {
        /// Effective corner radius clamped to fit small rectangles.
        let r = min(cornerRadius, rect.width / 2, max(0, (rect.height - pointerHeight) / 2))
        /// Bottom Y coordinate of the rectangular bubble body.
        let bodyBottom = rect.maxY - pointerHeight

        var path = Path()
        // Start along the top edge after the top-left corner.
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: bodyBottom - r))
        path.addArc(
            center: CGPoint(x: rect.maxX - r, y: bodyBottom - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )

        if pointerHeight > 0.5, pointerWidth > 1 {
            /// Half-width of the pointer base.
            let halfW = pointerWidth / 2
            /// Safe pointer center staying clear of bottom rounded corners.
            let minX = rect.minX + r + halfW + 2
            let maxX = rect.maxX - r - halfW - 2
            let tipX = min(max(rect.minX + pointerCenterX, minX), max(minX, maxX))
            /// Right and left base vertices of the downward triangle.
            let rightBase = CGPoint(x: tipX + halfW, y: bodyBottom)
            let tip = CGPoint(x: tipX, y: rect.maxY)
            let leftBase = CGPoint(x: tipX - halfW, y: bodyBottom)

            path.addLine(to: rightBase)
            path.addArc(tangent1End: tip, tangent2End: leftBase, radius: pointerTipRadius)
            path.addLine(to: leftBase)
        }

        path.addLine(to: CGPoint(x: rect.minX + r, y: bodyBottom))
        path.addArc(
            center: CGPoint(x: rect.minX + r, y: bodyBottom - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(
            center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
