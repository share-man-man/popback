// Paginated horizontal history card grid with SQLite predicate pushdown and cell-scoped selection observation.
import AppKit
import SwiftData
import SwiftUI

/// Stable row descriptor pairing a precomputed index with a live `ClipboardItem` so arrow-key selection
/// changes never reallocate an `Array(items.enumerated())` buffer across thousands of cards.
private struct IndexedHistoryRow: Identifiable {
    /// Zero-based position in the active filtered history list.
    let index: Int
    /// Live SwiftData clipboard record.
    let item: ClipboardItem

    /// Keyed by SwiftData's `persistentModelID` so deleting and undoing a clip (which reuses `item.id`)
    /// never shifts or collides cell identities.
    var id: PersistentIdentifier { item.persistentModelID }
}

struct CardGridView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Pinboard.displayOrder)
    private var pinboards: [Pinboard]

    /// Pre-indexed rows currently loaded in the horizontal grid window.
    @State private var rows: [IndexedHistoryRow] = []
    /// Current pagination cap, expanded seamlessly as the user scrolls or navigates near the end.
    @State private var fetchLimit: Int = SearchState.initialFetchBatchSize
    /// Guards pagination so a single loaded page never triggers re-entrant expansion more than once.
    @State private var lastExpandedFromCount: Int = 0
    /// Whether additional matching history records exist beyond `fetchLimit`.
    @State private var hasMorePages: Bool = false
    /// Last `historyScrollResetGeneration` applied to this grid, detecting new-copy leading resets on presentation.
    @State private var appliedScrollResetGeneration: Int = 0
    /// Active background search task cancelled automatically when a newer query supersedes it.
    @State private var activeQueryTask: Task<Void, Never>?
    /// Monotonically increasing token ensuring stale background search completions are discarded.
    @State private var queryRequestToken: Int = 0

    /// Active rows whose backing SwiftData models are still attached, guarding against deleted frames before reload.
    private var liveRows: [IndexedHistoryRow] {
        rows.filter { !$0.item.isDeleted && $0.item.modelContext != nil }
    }

    var body: some View {
        /// Snapshot of live rows for this render pass.
        let visibleRows = liveRows

        Group {
            if visibleRows.isEmpty {
                PanelEmptyState(
                    title: appState.searchState.hasCommittedCriteria ? "No Results" : "Copy anything",
                    systemImage: appState.searchState.hasCommittedCriteria ? "magnifyingglass" : "clipboard",
                    message: appState.searchState.hasCommittedCriteria
                        ? "Try a different search or filter"
                        : "Your clipboard history will appear here"
                )
            } else {
                PanelCardGrid(
                    scrollResetGeneration: appState.historyScrollResetGeneration,
                    leadingItemID: visibleRows.first.map { AnyHashable($0.id) },
                    onScrollToLeading: {
                        appState.searchState.selectLeadingForEdgeScrollButton()
                    }
                ) { size in
                    // `ForEach` MUST remain the direct, unwrapped child of `LazyHGrid` so SwiftUI
                    // lazily materializes only the ~8 visible cards instead of the entire page.
                    ForEach(visibleRows) { row in
                        HistoryCardCell(
                            row: row,
                            cardSize: size,
                            pinboards: pinboards,
                            onCardAppear: { appearedIndex in
                                loadNextPageIfNeeded(approachingIndex: appearedIndex)
                            },
                            onDelete: {
                                restoreSelectionAfterDeletingItem(at: row.index)
                            }
                        )
                        .id(row.id)
                    }
                } scrollObserver: { proxy in
                    HistorySelectionScrollObserver(
                        rows: visibleRows,
                        proxy: proxy,
                        onApproachEnd: { selectedIdx in
                            loadNextPageIfNeeded(approachingIndex: selectedIdx)
                        }
                    )
                }
            }
        }
        .onChange(of: appState.selectedTab) { _, newTab in
            if newTab == .history {
                if appState.searchState.hasCommittedCriteria {
                    reloadItemsAsync(resetPagination: false)
                } else {
                    reloadItems(resetPagination: false)
                }
            }
        }
        .onChange(of: appState.panelPresentationID) { _, _ in
            /// Whether a new copy (or paste reset) occurred while the panel was closed.
            let shouldResetToLeading = appState.historyScrollResetGeneration != appliedScrollResetGeneration
            if shouldResetToLeading {
                appliedScrollResetGeneration = appState.historyScrollResetGeneration
                // Always refresh the first page of History even if currently on a Pinboard tab so
                // switching back to History later lands cleanly on the newest card.
                if appState.searchState.hasCommittedCriteria {
                    reloadItemsAsync(resetPagination: true)
                } else {
                    reloadItems(resetPagination: true)
                }
                if appState.selectedTab == .history {
                    appState.searchState.snapSelectionToLeading(itemCount: rows.count)
                }
            } else if appState.selectedTab == .history {
                // No copies arrived while closed: keep the user's loaded pagination depth and scroll offset intact.
                if appState.searchState.hasCommittedCriteria {
                    reloadItemsAsync(resetPagination: false)
                } else {
                    reloadItems(resetPagination: false)
                }
            }
        }
        .onChange(of: appState.searchState.debouncedSearchText) { _, _ in
            if appState.selectedTab == .history {
                reloadItemsAsync(resetPagination: true)
            } else {
                appState.searchState.finishQueryExecution()
            }
        }
        .onChange(of: appState.searchState.selectedContentTypes) { _, _ in
            if appState.selectedTab == .history {
                reloadItemsAsync(resetPagination: true)
            }
        }
        .onChange(of: appState.searchState.dateFilter) { _, _ in
            if appState.selectedTab == .history {
                reloadItemsAsync(resetPagination: true)
            }
        }
        .onChange(of: appState.searchState.sourceApp) { _, _ in
            if appState.selectedTab == .history {
                reloadItemsAsync(resetPagination: true)
            }
        }
        .onChange(of: appState.historyRevision) { _, _ in
            // Skip background query & UI work completely while the panel is hidden; `panelPresentationID`
            // reloads the latest page on demand when the user summons the panel.
            guard appState.panelController.isVisible,
                  appState.selectedTab == .history else {
                return
            }
            reloadItems(resetPagination: false)
        }
        .onAppear {
            appliedScrollResetGeneration = appState.historyScrollResetGeneration
            reloadItems(resetPagination: true)
        }
    }

    /// Executes a synchronous bounded fetch for instant panel presentation when no text scan is needed.
    /// - Parameter resetPagination: Resets `fetchLimit` back to `initialFetchBatchSize` when `true`.
    private func reloadItems(resetPagination: Bool) {
        activeQueryTask?.cancel()
        activeQueryTask = nil
        queryRequestToken &+= 1
        appState.searchState.finishQueryExecution()

        if resetPagination {
            fetchLimit = SearchState.initialFetchBatchSize
            lastExpandedFromCount = 0
        }
        /// Active page limit for this query pass.
        let activeLimit = fetchLimit
        /// Fetch `activeLimit + 1` records to detect whether another page exists without a separate `COUNT(*)`.
        let fetched = (try? appState.searchState.fetchFilteredItems(
            in: modelContext,
            limit: activeLimit + 1
        )) ?? []

        hasMorePages = fetched.count > activeLimit
        /// Visible slice capped to `activeLimit` attached records.
        let pageItems = Array(fetched.prefix(activeLimit)).filter { !$0.isDeleted && $0.modelContext != nil }
        applyLoadedItems(pageItems)
    }

    /// Runs search and filter queries asynchronously on a background `ModelContext` so typing stays 60/120fps smooth.
    /// - Parameter resetPagination: Resets `fetchLimit` back to `initialFetchBatchSize` when `true`.
    private func reloadItemsAsync(resetPagination: Bool) {
        if resetPagination {
            fetchLimit = SearchState.initialFetchBatchSize
            lastExpandedFromCount = 0
        }

        // Clearing all criteria takes the instant `LIMIT 200` fast path with zero spinner delay.
        if !appState.searchState.hasCommittedCriteria {
            reloadItems(resetPagination: false)
            return
        }

        guard let container = appState.modelContainer else {
            reloadItems(resetPagination: false)
            return
        }

        activeQueryTask?.cancel()
        queryRequestToken &+= 1
        /// Token identifying this specific background query generation.
        let currentToken = queryRequestToken
        /// Active page limit requested for this search pass.
        let activeLimit = fetchLimit
        /// Immutable thread-safe query specification (`activeLimit + 1` probes whether more pages exist).
        let snapshot = appState.searchState.makeQuerySnapshot(limit: activeLimit + 1)

        // Ensure pending main-context edits (such as a recent title rename or text edit) are visible to background readers.
        if modelContext.hasChanges {
            try? modelContext.save()
        }

        appState.searchState.beginQueryExecution()
        activeQueryTask = Task { @MainActor in
            /// Ordered persistent IDs returned from the off-main-thread SQLite scan.
            let matchedIDs = try? await SearchState.fetchMatchingIDsInBackground(
                snapshot: snapshot,
                container: container
            )
            guard !Task.isCancelled, currentToken == queryRequestToken else { return }
            defer { appState.searchState.finishQueryExecution() }

            guard let matchedIDs else { return }
            hasMorePages = matchedIDs.count > activeLimit
            /// Resolve only the visible page slice back onto `mainContext` (at most `activeLimit` lightweight lookups).
            let pageItems = matchedIDs
                .prefix(activeLimit)
                .compactMap { modelContext.model(for: $0) as? ClipboardItem }
                .filter { !$0.isDeleted && $0.modelContext != nil }
            applyLoadedItems(pageItems)
        }
    }

    /// Expands `fetchLimit` once per page boundary when scrolling or keyboard navigation nears the loaded tail.
    /// - Parameter approachingIndex: Zero-based index of the card currently appearing or selected.
    private func loadNextPageIfNeeded(approachingIndex: Int) {
        /// Loaded row count at this moment.
        let currentCount = rows.count
        guard hasMorePages,
              currentCount > lastExpandedFromCount,
              approachingIndex >= max(0, currentCount - SearchState.paginationPrefetchThreshold) else {
            return
        }
        lastExpandedFromCount = currentCount
        fetchLimit += SearchState.fetchBatchIncrement
        Task { @MainActor in
            if appState.searchState.hasCommittedCriteria {
                reloadItemsAsync(resetPagination: false)
            } else {
                reloadItems(resetPagination: false)
            }
        }
    }

    /// Rebuilds `rows` once per data change and synchronizes `AppState` keyboard navigation state.
    /// - Parameter items: Attached `ClipboardItem` slice to display.
    private func applyLoadedItems(_ items: [ClipboardItem]) {
        rows = items.enumerated().map { IndexedHistoryRow(index: $0.offset, item: $0.element) }
        appState.currentFilteredItems = items
        appState.searchState.ensureSelection(itemCount: items.count)
    }

    /// Synchronizes local list state after a card menu deletion and keeps selection on the replacement slot.
    /// - Parameter deletedIndex: Index of the card that was just deleted.
    private func restoreSelectionAfterDeletingItem(at deletedIndex: Int) {
        /// Remaining live items after the deleted model has been detached from SwiftData.
        let remaining = liveRows.map(\.item)
        rows = remaining.enumerated().map { IndexedHistoryRow(index: $0.offset, item: $0.element) }
        appState.currentFilteredItems = remaining
        guard !remaining.isEmpty else {
            appState.searchState.selectedIndex = nil
            return
        }

        appState.searchState.selectedIndex = min(deletedIndex, remaining.count - 1)
    }
}

/// Cell wrapper isolating `selectedIndex` observation so arrow-key navigation updates only visible cards
/// instead of re-evaluating `CardGridView.body` across the entire loaded history array.
private struct HistoryCardCell: View {
    /// Indexed row rendered by this cell.
    let row: IndexedHistoryRow
    /// Card dimensions computed by `PanelCardGrid`.
    let cardSize: CGSize
    /// Available pinboards for the card context menu.
    let pinboards: [Pinboard]
    /// Callback notifying pagination when this cell enters the viewport.
    let onCardAppear: (Int) -> Void
    /// Callback invoked after deleting this card via its menu.
    let onDelete: () -> Void

    @Environment(AppState.self) private var appState

    var body: some View {
        ClipboardCardView(
            item: row.item,
            isSelected: appState.searchState.selectedIndex == row.index,
            searchText: appState.searchState.debouncedSearchText,
            cardWidth: cardSize.width,
            cardHeight: cardSize.height,
            pinboards: pinboards,
            onSelect: { _ in
                appState.searchState.selectedIndex = row.index
            },
            onPaste: { selected in
                appState.paste(selected)
            },
            onDelete: onDelete
        )
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(DesignTokens.QuickLook.anchorCoordinateSpaceName))
        } action: { frame in
            appState.cardAnchors.update(frame: frame, for: row.item.id, in: .history)
        }
        .onAppear {
            onCardAppear(row.index)
        }
        .onDisappear {
            /// Skip removing the anchor when an undo already mounted a live replacement with the same clip UUID.
            let hasLiveReplacement = appState.currentFilteredItems.contains {
                !$0.isDeleted && $0.modelContext != nil && $0.id == row.item.id
            }
            if !hasLiveReplacement {
                appState.cardAnchors.remove(itemID: row.item.id, in: .history)
            }
        }
    }
}

/// Zero-size observer scrolling the horizontal shelf when `selectedIndex` changes without invalidating `CardGridView`.
private struct HistorySelectionScrollObserver: View {
    /// Currently visible rows indexed in display order.
    let rows: [IndexedHistoryRow]
    /// Scroll proxy controlling the enclosing horizontal `PanelCardGrid`.
    let proxy: ScrollViewProxy
    /// Pagination prefetch callback triggered when keyboard navigation approaches the end of the page.
    let onApproachEnd: (Int) -> Void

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
                if appState.searchState.consumeInstantScrollReset() {
                    // `ScrollView(.horizontal).id(scrollResetGeneration)` already mounted at `x = 0`.
                    return
                }
                onApproachEnd(idx)
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(rows[idx].id, anchor: .center)
                }
            }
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
