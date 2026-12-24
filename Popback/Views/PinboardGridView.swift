// Modified for Popback on 2026-11-27. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Pre-indexed pinboard row preventing `Array(entries.enumerated())` reallocation during arrow-key navigation.
private struct IndexedPinboardRow: Identifiable {
    /// Zero-based display slot in the active pinboard.
    let index: Int
    /// Persisted pinboard membership record.
    let entry: PinboardEntry
    /// Backing clipboard item attached to `entry`.
    let item: ClipboardItem

    /// Keyed by SwiftData's `persistentModelID` so undoing a removed entry always mounts cleanly.
    var id: PersistentIdentifier { entry.persistentModelID }
}

struct PinboardGridView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext

    let pinboardId: UUID

    @Query(sort: \Pinboard.displayOrder) private var allPinboards: [Pinboard]

    @State private var orderedEntries: [PinboardEntry] = []
    @State private var draggingEntry: PinboardEntry?

    private var pinboard: Pinboard? {
        allPinboards.first { $0.id == pinboardId }
    }

    /// Live pinboard rows whose link and backing clip are still attached to SwiftData.
    private var liveRows: [IndexedPinboardRow] {
        var result: [IndexedPinboardRow] = []
        result.reserveCapacity(orderedEntries.count)
        for entry in orderedEntries {
            guard !entry.isDeleted, entry.modelContext != nil,
                  let item = entry.clipboardItem,
                  !item.isDeleted, item.modelContext != nil else {
                continue
            }
            result.append(IndexedPinboardRow(index: result.count, entry: entry, item: item))
        }
        return result
    }

    var body: some View {
        /// Snapshot of live pinboard rows for this render pass so index access and `ForEach` stay aligned.
        let visibleRows = liveRows

        Group {
            if visibleRows.isEmpty {
                PanelEmptyState(
                    title: "Empty Pinboard",
                    systemImage: "pin.slash",
                    message: "Drag clips here or use the card menu"
                )
            } else {
                PanelCardGrid(
                    leadingItemID: visibleRows.first.map { AnyHashable($0.id) },
                    onScrollToLeading: {
                        appState.searchState.selectLeadingForEdgeScrollButton()
                    }
                ) { size in
                    // Keep `ForEach` as the direct child of `LazyHGrid` so card virtualization stays lazy.
                    ForEach(visibleRows) { row in
                        cardView(
                            entry: row.entry,
                            item: row.item,
                            index: row.index,
                            cardWidth: size.width,
                            cardHeight: size.height
                        )
                        .onGeometryChange(for: CGRect.self) { geo in
                            geo.frame(in: .named(DesignTokens.QuickLook.anchorCoordinateSpaceName))
                        } action: { frame in
                            appState.cardAnchors.update(frame: frame, for: row.item.id, in: .pinboard(pinboardId))
                        }
                        .onDisappear {
                            /// Skip removing the anchor when an undo already mounted a live replacement for the same clip UUID.
                            let hasLiveReplacement = appState.currentFilteredItems.contains {
                                !$0.isDeleted && $0.modelContext != nil && $0.id == row.item.id
                            }
                            if !hasLiveReplacement {
                                appState.cardAnchors.remove(itemID: row.item.id, in: .pinboard(pinboardId))
                            }
                        }
                        .id(row.id)
                    }
                } scrollObserver: { proxy in
                    PinboardSelectionScrollObserver(rows: visibleRows, proxy: proxy)
                }
                .onAppear {
                    syncNavigationItems(visibleRows.map(\.item))
                }
                .onChange(of: orderedEntries.map(\.persistentModelID)) { _, _ in
                    syncNavigationItems(liveRows.map(\.item))
                }
            }
        }
        .onAppear { syncEntries() }
        // A drag that ended outside the grid (on a tab, or cancelled) never
        // reaches the reorder delegate, which would leave the card dimmed.
        .onChange(of: appState.draggedClipboardItemID) { _, id in
            if id == nil { draggingEntry = nil }
        }
        .onChange(of: pinboard?.entries.map(\.persistentModelID)) { _, _ in syncEntries() }
        .onChange(of: appState.panelPresentationID) { _, _ in
            if appState.selectedTab == .pinboard(pinboardId) {
                syncEntries()
            }
        }
    }

    @ViewBuilder
    private func cardView(entry: PinboardEntry, item: ClipboardItem, index: Int, cardWidth: CGFloat, cardHeight: CGFloat) -> some View {
        let isDragging = draggingEntry?.id == entry.id

        PinboardSelectableCardCell(
            item: item,
            index: index,
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            pinboards: allPinboards,
            currentPinboardID: pinboardId,
            onRemoveFromPinboard: {
                removeEntry(entry)
            },
            onMoveToPinboard: { destination in
                takeOut(entry) { appState.moveToPinboard(entry, destination: destination) }
            }
        )
        .opacity(isDragging ? 0.3 : 1.0)
        .scaleEffect(isDragging ? 0.95 : 1.0)
        .animation(.easeInOut(duration: 0.15), value: isDragging)
        .onDrag {
            draggingEntry = entry
            // Dropping on another pinboard's tab moves the clip there.
            appState.draggedClipboardItemID = item.id
            appState.draggedPinboardEntry = .init(entryID: entry.id, clipID: item.id, pinboardID: pinboardId)
            return item.dragProvider()
        }
        .onDrop(of: [.popbackClipboardItemID, .text], delegate: ReorderDropDelegate(
            target: entry,
            orderedEntries: $orderedEntries,
            draggingEntry: $draggingEntry,
            commitOrder: commitOrder
        ))
    }

    /// Refreshes ordered pinboard entries from SwiftData, comparing persistent IDs so restored entries with reused UUIDs always sync.
    private func syncEntries() {
        /// Attached entries belonging to this pinboard ordered by display position.
        let current = (pinboard?.entries ?? [])
            .filter { entry in
                guard !entry.isDeleted, entry.modelContext != nil,
                      let item = entry.clipboardItem else { return false }
                return !item.isDeleted && item.modelContext != nil
            }
            .sorted { $0.displayOrder < $1.displayOrder }
        if orderedEntries.map(\.persistentModelID) != current.map(\.persistentModelID) {
            orderedEntries = current
        }
        syncNavigationItems(current.compactMap(\.clipboardItem))
    }

    private func syncNavigationItems(_ items: [ClipboardItem]) {
        appState.currentFilteredItems = items
        appState.searchState.ensureSelection(itemCount: items.count)
    }

    private func commitOrder() {
        for (index, entry) in orderedEntries.enumerated() {
            entry.displayOrder = index
        }
    }

    private func removeEntry(_ entry: PinboardEntry) {
        takeOut(entry) { appState.removeFromPinboard(entry) }
    }

    /// Runs `change`, which takes `entry` out of this pinboard, and keeps the
    /// selection on the card that slides into its place.
    private func takeOut(_ entry: PinboardEntry, _ change: () -> Void) {
        let removedIndex = orderedEntries.firstIndex { $0.id == entry.id } ?? appState.searchState.selectedIndex ?? 0
        orderedEntries.removeAll { $0.id == entry.id }
        change()
        syncNavigationItems(orderedEntries.compactMap(\.clipboardItem))
        if !orderedEntries.isEmpty {
            appState.searchState.selectedIndex = min(removedIndex, orderedEntries.count - 1)
        }
    }
}

// MARK: - DropDelegate

private struct ReorderDropDelegate: DropDelegate {
    let target: PinboardEntry
    @Binding var orderedEntries: [PinboardEntry]
    @Binding var draggingEntry: PinboardEntry?
    let commitOrder: () -> Void

    func dropEntered(info: DropInfo) {
        guard let source = draggingEntry, source.id != target.id else { return }
        guard let sourceIndex = orderedEntries.firstIndex(where: { $0.id == source.id }),
              let destIndex = orderedEntries.firstIndex(where: { $0.id == target.id }) else { return }

        withAnimation(.easeInOut(duration: 0.2)) {
            orderedEntries.move(
                fromOffsets: IndexSet(integer: sourceIndex),
                toOffset: destIndex > sourceIndex ? destIndex + 1 : destIndex
            )
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        commitOrder()
        draggingEntry = nil
        return true
    }

    func dropExited(info: DropInfo) {
        // keep current order
    }

    func validateDrop(info: DropInfo) -> Bool {
        draggingEntry != nil
    }
}

/// Cell wrapper isolating `selectedIndex` observation inside pinboards so arrow keys never re-evaluate `PinboardGridView.body`.
private struct PinboardSelectableCardCell: View {
    /// Backing clipboard item displayed by the card.
    let item: ClipboardItem
    /// Zero-based slot index within the pinboard.
    let index: Int
    /// Card width in points.
    let cardWidth: CGFloat
    /// Card height in points.
    let cardHeight: CGFloat
    /// All pinboards available in the move/add submenus.
    let pinboards: [Pinboard]
    /// Owning pinboard identifier.
    let currentPinboardID: UUID
    /// Handler removing this entry from the pinboard.
    let onRemoveFromPinboard: () -> Void
    /// Handler moving this entry to another pinboard.
    let onMoveToPinboard: (Pinboard) -> Void

    @Environment(AppState.self) private var appState

    var body: some View {
        ClipboardCardView(
            item: item,
            isSelected: appState.searchState.selectedIndex == index,
            searchText: "",
            cardWidth: cardWidth,
            cardHeight: cardHeight,
            pinboards: pinboards,
            enableDrag: false,
            showsManagementMenu: false,
            onSelect: { _ in
                appState.searchState.selectedIndex = index
            },
            onPaste: { selected in
                appState.paste(selected)
            },
            onRemoveFromPinboard: onRemoveFromPinboard,
            currentPinboardID: currentPinboardID,
            onMoveToPinboard: onMoveToPinboard
        )
    }
}

/// Zero-size observer scrolling the pinboard row when `selectedIndex` changes without rebuilding `PinboardGridView`.
private struct PinboardSelectionScrollObserver: View {
    /// Indexed live rows currently rendered in the pinboard.
    let rows: [IndexedPinboardRow]
    /// Horizontal scroll view proxy.
    let proxy: ScrollViewProxy

    @Environment(AppState.self) private var appState

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onChange(of: appState.searchState.selectedIndex) { _, newIndex in
                guard let idx = newIndex, idx < rows.count else { return }
                if appState.searchState.consumeExternalLeadingScroll() {
                    return
                }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(rows[idx].id, anchor: .center)
                }
            }
    }
}
