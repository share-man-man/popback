import AppKit
import SwiftUI

enum DesignTokens {
    // MARK: - Brand Theme (W3 Warm Ivory & Terracotta Orange)

    /// Shared warm terracotta brand tokens aligned with the W3 app icon across all surfaces.
    enum Brand {
        /// Primary terracotta orange accent (`#EA6218`), mirrored by `AccentColor.colorset`.
        static let accent = Color(red: 0.918, green: 0.384, blue: 0.094)
        /// Brighter warm orange used where higher contrast is needed on dark surfaces.
        static let darkModeAccent = Color(red: 0.976, green: 0.525, blue: 0.212)
        /// Dynamic terracotta accent adapting automatically between light and dark mode
        /// regardless of macOS System Settings accent color overrides.
        static let adaptiveAccent = Color(nsColor: NSColor(name: nil) { appearance in
            /// Whether the active appearance resolves to a dark macOS theme.
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 0.976, green: 0.525, blue: 0.212, alpha: 1.0)
                : NSColor(srgbRed: 0.918, green: 0.384, blue: 0.094, alpha: 1.0)
        })

        /// Adaptive brand accent matching the active light or dark appearance.
        /// - Parameter colorScheme: Active system or app appearance.
        static func accent(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark ? darkModeAccent : accent
        }
    }

    // MARK: - Content Type Accent Colors

    /// Warm, Apple-native card header palette harmonized with the W3 terracotta theme.
    /// Every content type retains a distinct hue while avoiding cold blue clashes.
    /// - Parameter contentType: The type whose default accent is being displayed.
    static func typeTint(for contentType: ContentType) -> Color {
        switch contentType {
        case .plainText:
            // Primary warm terracotta orange echoing the popped card rim on the app icon.
            return Brand.accent
        case .richText:
            // Warm amber gold inspired by Apple Notes.
            return Color(red: 0.808, green: 0.525, blue: 0.118)
        case .html:
            // Warm terracotta rose.
            return Color(red: 0.776, green: 0.322, blue: 0.278)
        case .image:
            // Muted plum-berry rose.
            return Color(red: 0.694, green: 0.349, blue: 0.455)
        case .url:
            // Warm sage-teal harmonizing with warm ivory surfaces.
            return Color(red: 0.165, green: 0.522, blue: 0.486)
        case .fileURL:
            // Calm warm slate so file cards stay distinct from the terracotta selection ring.
            return Color(red: 0.373, green: 0.435, blue: 0.506)
        case .color, .unknown:
            // Warm stone graphite.
            return Color(red: 0.439, green: 0.412, blue: 0.384)
        }
    }

    // MARK: - Card

    enum Card {
        static let cornerRadius: CGFloat = 8
        /// Colored band across the top of the card, edge to edge.
        static let headerHeight: CGFloat = 36
        /// Gap between the header's left edge and its type label.
        static let headerLeadingPadding: CGFloat = 12
        static let footerHeight: CGFloat = 28
        /// Left and right inset of the footer row.
        static let footerHorizontalPadding: CGFloat = 8
        /// Relative luminance threshold above which dark foreground text is preferred over white text.
        /// Tuned higher than the geometric 0.179 midpoint so saturated mid-dark colors (e.g. `#168485`) keep crisp white labels.
        static let darkForegroundLuminanceThreshold: Double = 0.36

        static func backgroundColor(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 0.125, green: 0.118, blue: 0.110)
                : Color(red: 0.996, green: 0.992, blue: 0.984)
        }

        /// Subtle warm highlight fill used when a history card is selected.
        /// - Parameter colorScheme: Active system or app appearance.
        static func selectedBackgroundColor(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 0.165, green: 0.132, blue: 0.112)
                : Color(red: 1.0, green: 0.972, blue: 0.950)
        }

        static func borderColor(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 1.0, green: 0.97, blue: 0.93).opacity(0.11)
                : Color(red: 0.28, green: 0.22, blue: 0.16).opacity(0.10)
        }

        /// The resting border, a step darker (lighter in dark mode).
        static func hoverBorderColor(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 1.0, green: 0.97, blue: 0.93).opacity(0.22)
                : Color(red: 0.28, green: 0.22, blue: 0.16).opacity(0.20)
        }
    }

    // MARK: - Card Grid

    /// Layout of the horizontal card row under the navigation bar. Cards take
    /// the row's full height, so the panel height decides the card size and
    /// no empty band is left above or below them.
    enum Grid {
        /// Above the cards. With the navigation bar's own 8pt below the
        /// search field this reads as the same 16pt gap as the sides, and it
        /// leaves room for the hover lift and scale.
        static let topPadding: CGFloat = 8
        static let bottomPadding: CGFloat = 16
        static let horizontalPadding: CGFloat = 16
        static let cardSpacing: CGFloat = 12
        /// Safety floor only, kept below the smallest card the Card Size
        /// slider produces (a 240pt panel with a 44pt bar and 24pt of padding
        /// leaves 172pt for cards).
        static let minCardHeight: CGFloat = 140
        /// Card width relative to its height.
        static let cardAspectRatio: CGFloat = 1.16
        /// Horizontal scroll distance (in points) past the leading edge required before showing the edge return tab.
        nonisolated static let scrollToLeadingThreshold: CGFloat = 12
        /// Semicircle radius of the flush left-edge "Scroll to Start" tab (`width = radius`, `height = radius * 2`).
        static let leadingScrollTabRadius: CGFloat = 19
        /// Extra horizontal reveal added on hover so the flush semicircle subtly slides out toward the pointer.
        static let leadingScrollTabHoverOutset: CGFloat = 3
        /// Font size of the left chevron inside the flush edge tab.
        static let leadingScrollTabIconSize: CGFloat = 12

        /// Determines whether the scroll document has moved far enough past the leading edge to reveal the return button.
        /// - Parameter contentMinX: `minX` of the scroll content frame measured in the scroll view's coordinate space.
        /// - Returns: `true` when scrolled past `scrollToLeadingThreshold` (ignoring elastic bounce jitter near `0`).
        nonisolated static func isScrolledPastLeading(contentMinX: CGFloat) -> Bool {
            contentMinX < -scrollToLeadingThreshold
        }
    }

    // MARK: - Card Header

    enum Header {
        static let titleFont: Font = .system(size: 12, weight: .semibold)
        static let typeIconFont: Font = .system(size: 11, weight: .semibold)
        static let subtitleFont: Font = .system(size: 11, weight: .regular)
        static let subtitleOpacity: Double = 0.8
        /// macOS app icons draw their rounded square at 824 of 1024 points,
        /// with transparent margin around it. Sizes below are measured on
        /// that visible square, not on the image.
        static let appIconBodyRatio: CGFloat = 824.0 / 1024.0
        /// The source app icon's visible square, whole inside the header.
        static let appIconBodySize: CGFloat = 26
        /// Gap between the icon's visible square and the card's right edge;
        /// matches the space above and below it in the 36pt header.
        static let appIconTrailingPadding: CGFloat = 5
    }

    // MARK: - Card Body

    enum Body {
        /// Inset of text-like content (text, links, files) from the card edges.
        /// Images and colors run edge to edge.
        static let padding: CGFloat = 12
        /// The macOS body text size.
        static let fontSize: CGFloat = 13
        static let lineSpacing: CGFloat = 3
        /// Height of the fade that ends body text cut off by the card.
        static let bottomFadeHeight: CGFloat = 18

        static func textColor(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 0.925, green: 0.906, blue: 0.882)
                : Color(red: 0.169, green: 0.153, blue: 0.141)
        }
    }

    // MARK: - Card Footer

    /// Secondary facts under the content (size, length, domain), as plain text.
    enum Footer {
        static let font: Font = .system(size: 11, weight: .regular)

        static func textColor(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 0.66, green: 0.63, blue: 0.59)
                : Color(red: 0.44, green: 0.40, blue: 0.36)
        }
    }

    // MARK: - Card Selection

    enum Selection {
        static let borderColor = Brand.accent
        static let borderWidth: CGFloat = 2.25
        static let defaultBorderWidth: CGFloat = 0.75
        // Shadows lean down (y > 0) like light from above, and stay soft:
        // resting cards barely lift off the panel, hover and selection a bit more.
        static let selectedShadowOpacity: Double = 0.22
        static let selectedShadowRadius: CGFloat = 10
        static let selectedShadowY: CGFloat = 4
        static let defaultShadowOpacity: Double = 0.06
        static let defaultShadowRadius: CGFloat = 2
        static let defaultShadowY: CGFloat = 1
        // Hover stays neutral and quiet; the accent color is for selection.
        static let hoverShadowOpacity: Double = 0.10
        static let hoverShadowRadius: CGFloat = 8
        static let hoverShadowY: CGFloat = 3
        static let hoverLift: CGFloat = -2
        static let hoverAnimation: Animation = .easeOut(duration: 0.18)
    }

    // MARK: - Navigation Bar

    enum Nav {
        static let height: CGFloat = 44
        /// Height of the inline warning bar shown below the nav bar when Direct Paste lacks Accessibility.
        static let bannerHeight: CGFloat = 32
        static let horizontalPadding: CGFloat = 16
        /// Gap between the search field, toolbar dividers, tab row and action
        /// buttons: the standard 8pt spacing between related macOS controls.
        static let itemSpacing: CGFloat = 8
        static let tabHeight: CGFloat = 28
        static let tabCornerRadius: CGFloat = 8
        static let activeFont: Font = .system(size: 13, weight: .medium)
        static let inactiveFont: Font = .system(size: 13, weight: .regular)
        static let dotSize: CGFloat = 8
        /// Fixed square slot width shared by leading icons, pinboard dots, and ⌘ shortcut badges
        /// so holding ⌘ swaps badges in place without shifting tab widths.
        static let leadingSlotSize: CGFloat = 14
        /// Square canvas size used when drawing colored pinboard dots in menus.
        static let menuDotCanvasSize: CGFloat = 14
        /// Vertical gap below a pinboard tab pill before anchoring its right-click context menu,
        /// aligning the menu's top edge cleanly with the bottom of the navigation bar.
        static let contextMenuGap: CGFloat = 8
        /// Subtle tint opacity applied to an active vibrant pinboard tab in dark appearance.
        static let coloredTabActiveOpacityDark: Double = 0.18
        /// Subtle tint opacity applied to an active vibrant pinboard tab in light appearance.
        static let coloredTabActiveOpacityLight: Double = 0.12
        static let searchIconSize: CGFloat = 16
        static let searchWidth: CGFloat = 260
        /// Narrowest the tab row gets before the search field gives way.
        static let tabGroupMinWidth: CGFloat = 120
        /// Width of the fade on a tab row edge that has more tabs past it.
        static let tabEdgeFadeWidth: CGFloat = 28

        static func activeBackground(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color.white.opacity(0.10)
                : Color.black.opacity(0.06)
        }

        static func searchBackground(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color.white.opacity(0.08)
                : Color.black.opacity(0.08)
        }

        static func activeTextColor(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(white: 0.95)
                : Color(white: 0.16)
        }

        static func inactiveTextColor(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(white: 0.75)
                : Color(white: 0.38)
        }
    }

    // MARK: - Pinboard Editor Popover

    /// Shared geometry tokens for the compact pinboard create/edit popover anchored to the nav bar.
    enum PinboardEditor {
        /// Total width of the popover content area.
        static let popoverWidth: CGFloat = 276
        /// Inner content margin around the editor stack.
        static let contentPadding: CGFloat = 14
        /// Vertical spacing between name input, preset color row, and action buttons.
        static let sectionSpacing: CGFloat = 12
        /// Diameter of the live preview dot shown next to the name field.
        static let previewDotSize: CGFloat = 10
        /// Diameter of each selectable preset color swatch, leaving a crisp gap inside the selection ring.
        static let swatchSize: CGFloat = 16
        /// Outer bounding size of each swatch including its selection ring.
        static let swatchSlotSize: CGFloat = 24
        /// Stroke width of the selection ring drawn around the active color swatch.
        static let swatchSelectionRingWidth: CGFloat = 2
        /// Horizontal spacing between preset color swatches.
        static let swatchSpacing: CGFloat = 4
    }

    // MARK: - Checkerboard

    enum Checkerboard {
        static let cellSize: CGFloat = 8
        static let lightColor = Color(red: 0.996, green: 0.992, blue: 0.984)
        static let darkColor = Color(red: 0.957, green: 0.945, blue: 0.925)
    }

    // MARK: - Color Card

    /// Shared geometry and styling tokens for the Pantone-style framed color card body.
    enum ColorCard {
        /// Corner radius of the framed color swatch inside the card body.
        static let swatchCornerRadius: CGFloat = 8
        /// Hairline inner border width keeping very light or very dark swatches clearly bounded.
        static let swatchBorderWidth: CGFloat = 1
        /// Vertical spacing between the color swatch and its RGB caption.
        static let captionSpacing: CGFloat = 8
        /// Monospaced font for the secondary RGB readout beneath the swatch.
        static let rgbFont: Font = .system(size: 11, weight: .medium, design: .monospaced)
        /// Soft elevation shadow radius under the color swatch.
        static let swatchShadowRadius: CGFloat = 6
        /// Vertical offset for the subtle swatch shadow.
        static let swatchShadowY: CGFloat = 2
        /// Opacity of the color-tinted swatch shadow.
        static let swatchShadowOpacity: Double = 0.16
    }

    // MARK: - Clip Queue

    enum ClipQueue {
        /// Window size before the user resizes it: the header and about eight rows.
        static let defaultSize = CGSize(width: 300, height: 320)
        /// Smallest window size the user can resize to: the header and a few rows.
        static let minimumSize = CGSize(width: 240, height: 140)
        /// Gap to the screen's top right corner the first time the window shows.
        static let screenMargin: CGFloat = 12
        /// Length of the window's fade when it shows and hides.
        static let fadeDuration: TimeInterval = 0.15
        /// Height of the header with the title and its buttons.
        static let headerHeight: CGFloat = 38
        /// Width and height of a header button.
        static let headerButtonSize: CGFloat = 22
        /// Width and height of the Popback logo mark in the queue header.
        static let headerLogoSize: CGFloat = 18
        /// Width and height of the Popback logo mark in the empty queue state.
        static let emptyStateLogoSize: CGFloat = 34
        /// Height of a row's content; the list adds its own space around it.
        static let rowContentHeight: CGFloat = 22
        /// Vertical padding around the separator dividing pending and pasted rows.
        static let dividerVerticalPadding: CGFloat = 4
        /// Width and height of the remove button at the end of each row.
        static let removeButtonSize: CGFloat = 18
        /// Width of the column at the start of a row: a type icon, or an image's thumbnail.
        static let leadingColumnWidth: CGFloat = 22
        /// Height of an image's thumbnail in a row.
        static let thumbnailHeight: CGFloat = 18
        /// Corner radius of an image's thumbnail in a row.
        static let thumbnailCornerRadius: CGFloat = 3
        /// Longest text a row's tooltip shows; a longer clip is cut there.
        static let tooltipCharacterLimit = 600
        /// Animation of a row leaving the list.
        static let removeAnimation: Animation = .easeInOut(duration: 0.15)
    }

    // MARK: - Menu Bar

    enum MenuBar {
        /// Template image asset of the menu bar icon, also shown where the UI points to it.
        static let iconAssetName = "MenuBarIcon"
    }

    // MARK: - Onboarding

    /// Shared layout dimensions and Apple native minimalist palette for the welcome tour window.
    enum Onboarding {
        /// Window content size shared by the window controller and SwiftUI root view.
        /// Tall enough to show all three Step 1 feature cards without scrolling.
        static let windowSize = CGSize(width: 540, height: 748)
        /// Asset catalog name for the bundled history panel screenshot.
        static let historyPreviewAssetName = "OnboardingHistoryPreview"
        /// Asset catalog name for the bundled Clip Queue screenshot.
        static let clipQueuePreviewAssetName = "OnboardingClipQueuePreview"
        /// Asset catalog name for the bundled Quick Look preview screenshot.
        static let quickLookPreviewAssetName = "OnboardingQuickLookPreview"
        /// Horizontal content inset shared across steps and footer controls.
        static let horizontalPadding: CGFloat = 34
        /// Corner radius for grouped setting cards and preview frames.
        static let cardCornerRadius: CGFloat = 12
        /// Corner radius for embedded screenshot frames on the welcome step.
        static let previewCornerRadius: CGFloat = 8
        /// Fixed screenshot height for centered compact feature previews.
        static let compactPreviewHeight: CGFloat = 122
        /// Size of square icon tiles used in hint rows.
        static let iconTileSize: CGFloat = 34
        /// Corner radius for square icon tiles.
        static let iconTileCornerRadius: CGFloat = 9
        /// Height of the primary bottom call-to-action button.
        static let primaryButtonHeight: CGFloat = 40
        /// Corner radius of the primary bottom call-to-action button.
        static let primaryButtonCornerRadius: CGFloat = 10
        /// Single warm terracotta-orange accent matching the W3 app icon's popped card rim.
        static let accent = Brand.accent

        /// Subtle warm-neutral backdrop behind compact headers.
        /// - Parameter colorScheme: Active light or dark appearance.
        static func headerBackdrop(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 0.145, green: 0.137, blue: 0.129)
                : Color(red: 0.973, green: 0.965, blue: 0.953)
        }

        /// Neutral fill for grouped cards and hint rows.
        /// - Parameter colorScheme: Active light or dark appearance.
        static func cardFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color.white.opacity(0.05)
                : Color.black.opacity(0.024)
        }

        /// Crisp hairline stroke for grouped cards and screenshot stages.
        /// - Parameter colorScheme: Active light or dark appearance.
        static func cardBorder(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color.white.opacity(0.10)
                : Color.black.opacity(0.08)
        }

        /// Subtle warm-stone stage fill framing screenshots on the welcome step.
        /// - Parameter colorScheme: Active light or dark appearance.
        static func previewStageFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color(red: 0.129, green: 0.122, blue: 0.114)
                : Color(red: 0.957, green: 0.945, blue: 0.925)
        }

        /// Muted icon tile fill keeping non-accent iconography neutral and calm.
        /// - Parameter colorScheme: Active light or dark appearance.
        static func iconTileFill(for colorScheme: ColorScheme) -> Color {
            colorScheme == .dark
                ? Color.white.opacity(0.09)
                : Color.black.opacity(0.055)
        }
    }

    // MARK: - Quick Look Preview

    /// Shared geometry, spacing, sizing, and visual constants for anchored Quick Look previews.
    enum QuickLook {
        /// Named SwiftUI coordinate space on `HistoryPanelView` used to measure card anchor frames.
        static let anchorCoordinateSpaceName = "PopbackHistoryPanelAnchorSpace"
        /// Height of the top preview toolbar.
        static let toolbarHeight: CGFloat = 46
        /// Height of the bottom metadata footer.
        static let footerHeight: CGFloat = 34
        /// Corner radius of the Quick Look popover surface.
        static let cornerRadius: CGFloat = 14
        /// Minimum horizontal and top margin kept between the popover and screen edges.
        static let screenEdgeMargin: CGFloat = 16
        /// Vertical gap between the popover pointer tip and the target card's top border.
        static let cardAnchorGap: CGFloat = 6
        /// Width of the downward pointer triangle attached to the popover bottom edge.
        static let pointerWidth: CGFloat = 24
        /// Height of the downward pointer triangle attached to the popover bottom edge.
        static let pointerHeight: CGFloat = 11
        /// Tip rounding radius for the pointer triangle so it blends naturally with macOS popovers.
        static let pointerTipRadius: CGFloat = 2
        /// Minimum distance from the popover's left/right edges to the pointer base edge.
        static let pointerEdgeInset: CGFloat = 18
        /// Minimum popover width enforced across all previewers.
        static let minBubbleWidth: CGFloat = 320
        /// Minimum popover height enforced across all previewers.
        static let minBubbleHeight: CGFloat = 220
        /// Maximum popover width across wide displays.
        static let maxBubbleWidth: CGFloat = 960
        /// Maximum popover height across tall displays.
        static let maxBubbleHeight: CGFloat = 680
        /// Width of the left file-list sidebar in the File Group previewer.
        static let fileGroupSidebarWidth: CGFloat = 236
        /// Height of the active file sub-header above the detail viewer in File Group previews.
        static let fileDetailHeaderHeight: CGFloat = 40
        /// Maximum UTF-8 bytes loaded when previewing a local text/code file on disk.
        static let fileTextPreviewByteLimit = 256 * 1024
        /// Maximum child entries listed when previewing a local folder.
        static let folderPreviewItemLimit = 60
        /// Backdrop scrim opacity in dark appearance.
        static let backdropOpacityDark: Double = 0.30
        /// Backdrop scrim opacity in light appearance.
        static let backdropOpacityLight: Double = 0.20
        /// Duration of smooth popover repositioning when switching between cards.
        static let anchorTransitionDuration: Double = 0.16
        /// Warm ivory document sheet background for rendered RTF and HTML previews.
        static let documentPaperBackground = Color(red: 0.985, green: 0.980, blue: 0.970)
        /// Subtle dark surface fallback used when Quick Look renders without a window backdrop.
        static let standaloneSurfaceBackground = Color(white: 0.145)
        /// Preferred default size for compact color swatch previews (`46` toolbar + `294` body + `34` footer + dividers = `376` min).
        static let colorPreferredSize = CGSize(width: 390, height: 380)
        /// Preferred default size for structured link previews.
        static let linkPreferredSize = CGSize(width: 520, height: 340)
        /// Preferred expanded height for links carrying multiple query parameters.
        static let linkDetailedHeight: CGFloat = 430
        /// Preferred default size for single-file rich previews (PDF, text, image, media).
        static let singleFileRichSize = CGSize(width: 680, height: 500)
        /// Preferred default size for single-file metadata/app/missing previews.
        static let singleFileInfoSize = CGSize(width: 500, height: 370)
        /// Preferred default size for multi-file File Group split-pane previews.
        static let fileGroupPreferredSize = CGSize(width: 860, height: 540)
        /// Minimum size for fitted image previews.
        static let minImageBubbleSize = CGSize(width: 440, height: 290)
        /// Preferred default size for the fallback generic previewer.
        static let fallbackPreferredSize = CGSize(width: 480, height: 310)
    }
}

// MARK: - Color hex init helper

extension Color {
    init?(hex: String) {
        var hexSanitized = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        hexSanitized = hexSanitized.replacingOccurrences(of: "#", with: "")

        guard hexSanitized.count == 6,
              let hexNumber = UInt64(hexSanitized, radix: 16) else {
            return nil
        }

        let r = Double((hexNumber & 0xFF0000) >> 16) / 255.0
        let g = Double((hexNumber & 0x00FF00) >> 8) / 255.0
        let b = Double(hexNumber & 0x0000FF) / 255.0

        self.init(red: r, green: g, blue: b)
    }
}
