import CoreGraphics
import Foundation
import Observation

/// Tracks live card rectangles inside `HistoryPanelView` so the Quick Look popover can
/// anchor directly above the active card without triggering re-renders in card grids.
@MainActor
@Observable
final class CardAnchorStore {
    /// Measured card frames partitioned by `PanelTab` so hidden History cards never collide with Pinboard cards.
    private var framesByTab: [PanelTab: [UUID: CGRect]] = [:]

    /// Records or updates the measured frame of `itemID` inside `tab`.
    /// - Parameters:
    ///   - frame: Card rectangle measured in `DesignTokens.QuickLook.anchorCoordinateSpaceName`.
    ///   - itemID: Identifier of the card's `ClipboardItem`.
    ///   - tab: The `PanelTab` displaying this card.
    func update(frame: CGRect, for itemID: UUID, in tab: PanelTab) {
        /// Ignore degenerate frames reported during view teardown or hidden transitions.
        guard frame.width > 1, frame.height > 1 else { return }
        /// Existing frame for this card to skip redundant observation notifications.
        if let existing = framesByTab[tab]?[itemID], existing == frame {
            return
        }
        framesByTab[tab, default: [:]][itemID] = frame
    }

    /// Removes a card's cached anchor frame when it leaves the visible hierarchy.
    /// - Parameters:
    ///   - itemID: Identifier of the card's `ClipboardItem`.
    ///   - tab: The `PanelTab` that owned this card.
    func remove(itemID: UUID, in tab: PanelTab) {
        framesByTab[tab]?.removeValue(forKey: itemID)
    }

    /// Returns the measured frame for `itemID` in `tab`, if currently laid out.
    /// - Parameters:
    ///   - itemID: Identifier of the target `ClipboardItem`.
    ///   - tab: Currently active `PanelTab`.
    /// - Returns: The card frame in `HistoryPanelView` coordinates, or `nil` if offscreen.
    func frame(for itemID: UUID, in tab: PanelTab) -> CGRect? {
        framesByTab[tab]?[itemID]
    }

    /// Returns all currently laid-out card frames for `tab`, used for backdrop card hit-testing.
    /// - Parameter tab: Currently active `PanelTab`.
    /// - Returns: Mapping from `ClipboardItem.id` to its `HistoryPanelView` rectangle.
    func frames(in tab: PanelTab) -> [UUID: CGRect] {
        framesByTab[tab] ?? [:]
    }

    /// Clears all stored card anchors when the history panel hides or resets.
    func clear() {
        framesByTab.removeAll()
    }
}
