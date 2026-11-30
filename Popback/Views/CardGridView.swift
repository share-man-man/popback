import SwiftUI
import SwiftData

struct CardGridView: View {
    @Environment(AppState.self) private var appState
    @Query(sort: \ClipboardItem.copiedAt, order: .reverse)
    private var items: [ClipboardItem]
    @Query(sort: \Pinboard.displayOrder)
    private var pinboards: [Pinboard]

    @State private var filteredItems: [ClipboardItem] = []

    /// Active filtered clips still attached to SwiftData, excluding records already deleted before `@Query` refreshes.
    private var liveFilteredItems: [ClipboardItem] {
        filteredItems.filter { !$0.isDeleted && $0.modelContext != nil }
    }

    var body: some View {
        /// Snapshot of live history clips for this render pass so index access and `ForEach` stay aligned.
        let visibleItems = liveFilteredItems

        Group {
            if visibleItems.isEmpty {
                PanelEmptyState(
                    title: appState.searchState.isActive ? "No Results" : "Copy anything",
                    systemImage: appState.searchState.isActive ? "magnifyingglass" : "clipboard",
                    message: appState.searchState.isActive
                        ? "Try a different search or filter"
                        : "Your clipboard history will appear here"
                )
            } else {
                ScrollViewReader { proxy in
                    PanelCardGrid { size in
                        // Key each cell by SwiftData's `persistentModelID` instead of array index so
                        // deleting and undoing a clip (which reuses `item.id`) never shifts or collides cell identities.
                        ForEach(Array(visibleItems.enumerated()), id: \.element.persistentModelID) { index, item in
                            // The selection follows the index in the filtered history.
                            ClipboardCardView(
                                item: item,
                                isSelected: appState.searchState.selectedIndex == index,
                                searchText: appState.searchState.debouncedSearchText,
                                cardWidth: size.width,
                                cardHeight: size.height,
                                pinboards: pinboards,
                                onSelect: { _ in
                                    appState.searchState.selectedIndex = index
                                },
                                onPaste: { selected in
                                    appState.paste(selected)
                                },
                                onDelete: {
                                    restoreSelectionAfterDeletingItem(at: index)
                                }
                            )
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .named(DesignTokens.QuickLook.anchorCoordinateSpaceName))
                            } action: { frame in
                                appState.cardAnchors.update(frame: frame, for: item.id, in: .history)
                            }
                            .onDisappear {
                                /// Skip removing the anchor when an undo already mounted a live replacement with the same clip UUID.
                                let hasLiveReplacement = liveFilteredItems.contains { $0.id == item.id }
                                if !hasLiveReplacement {
                                    appState.cardAnchors.remove(itemID: item.id, in: .history)
                                }
                            }
                            .id(item.persistentModelID)
                        }
                    }
                    .onChange(of: appState.searchState.selectedIndex) { _, newIndex in
                        /// Live cards aligned with the updated selection index.
                        let currentItems = liveFilteredItems
                        if let idx = newIndex, idx < currentItems.count {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(currentItems[idx].persistentModelID, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .onChange(of: items) { _, newItems in
            if appState.selectedTab == .history {
                updateFilteredItems(from: newItems)
            }
        }
        .onChange(of: appState.selectedTab) { _, newTab in
            if newTab == .history {
                updateFilteredItems(from: items)
            }
        }
        .onChange(of: appState.panelPresentationID) { _, _ in
            if appState.selectedTab == .history {
                updateFilteredItems(from: items)
            }
        }
        .onChange(of: appState.searchState.debouncedSearchText) { _, _ in
            if appState.selectedTab == .history {
                updateFilteredItems(from: items)
            }
        }
        .onChange(of: appState.searchState.selectedContentTypes) { _, _ in
            if appState.selectedTab == .history {
                updateFilteredItems(from: items)
            }
        }
        .onChange(of: appState.searchState.dateFilter) { _, _ in
            if appState.selectedTab == .history {
                updateFilteredItems(from: items)
            }
        }
        .onChange(of: appState.searchState.sourceApp) { _, _ in
            if appState.selectedTab == .history {
                updateFilteredItems(from: items)
            }
        }
        .onAppear {
            updateFilteredItems(from: items)
        }
    }

    /// Recomputes filtered history items from attached SwiftData records and synchronizes keyboard selection.
    /// - Parameter sourceItems: Raw clipboard history items provided by `@Query`.
    private func updateFilteredItems(from sourceItems: [ClipboardItem]) {
        /// Attached records only, preventing detached deleted models from entering the grid cache.
        let attachedItems = sourceItems.filter { !$0.isDeleted && $0.modelContext != nil }
        /// Filtered history matching active search and filter criteria.
        let updated = appState.searchState.filteredItems(from: attachedItems)
        filteredItems = updated
        appState.currentFilteredItems = updated
        appState.searchState.ensureSelection(itemCount: updated.count)
    }

    /// Synchronizes local list state after a card menu deletion and keeps selection on the replacement slot.
    /// - Parameter deletedIndex: Index of the card that was just deleted.
    private func restoreSelectionAfterDeletingItem(at deletedIndex: Int) {
        /// Remaining live cards after the deleted model has been detached from SwiftData.
        let remaining = liveFilteredItems
        filteredItems = remaining
        appState.currentFilteredItems = remaining
        guard !remaining.isEmpty else {
            appState.searchState.selectedIndex = nil
            return
        }

        appState.searchState.selectedIndex = min(deletedIndex, remaining.count - 1)
    }
}

struct PanelEmptyState: View {
    let title: LocalizedStringKey
    let systemImage: String
    let message: LocalizedStringKey

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(.tertiary)

            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.78))

                Text(message)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
