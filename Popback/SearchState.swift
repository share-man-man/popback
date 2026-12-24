import SwiftData
import SwiftUI

@MainActor
@Observable
final class SearchState {
    /// Initial number of history cards loaded into the horizontal shelf when opening the panel.
    nonisolated static let initialFetchBatchSize = 200
    /// Number of additional history cards appended each time scrolling approaches the loaded tail.
    nonisolated static let fetchBatchIncrement = 200
    /// Distance from the end of the loaded batch at which the next page is prefetched seamlessly.
    nonisolated static let paginationPrefetchThreshold = 24

    var searchText: String = ""
    var debouncedSearchText: String = ""
    var selectedContentTypes: Set<ContentType> = []
    /// Nil includes every source, including records without attribution.
    var sourceApp: SourceApp?
    var dateFilter: DateFilter = .all
    var selectedIndex: Int? = nil
    /// Suppresses smooth scroll animation when snapping selection back to index `0` before the panel appears.
    var pendingInstantScrollReset: Bool = false
    /// Skips the selection observer's duplicate `scrollTo` when the edge button is already animating to the start anchor.
    var pendingExternalLeadingScroll: Bool = false

    private var debounceTask: Task<Void, Never>?

    /// Bundle identifiers survive renames. Imported clips can have only a name or no attribution.
    enum SourceApp: Hashable {
        case bundle(String)
        case name(String)
        case unknown

        /// - Parameter item: A stored clip with its original source metadata.
        init(_ item: ClipboardItem) {
            if let id = item.sourceAppBundleId, !id.isEmpty {
                self = .bundle(id)
            } else if let name = item.sourceAppName, !name.isEmpty {
                self = .name(name)
            } else {
                self = .unknown
            }
        }
    }

    /// Collects source choices from the entire history, independently of other active filters.
    /// - Parameter items: History ordered newest first, so the latest available app name wins.
    static func sourceOptions(from items: [ClipboardItem]) -> [(source: SourceApp, title: String)] {
        /// Fallback to the bundle ID if no clip has a readable name for this app.
        var titles: [SourceApp: String] = [:]
        for item in items {
            /// Identity used for both menu choices and matching.
            let source = SourceApp(item)
            if titles[source, default: ""].isEmpty {
                titles[source] = item.sourceAppName ?? ""
            }
        }
        return titles.map { source, name in
            if !name.isEmpty { return (source, name) }
            if case .bundle(let id) = source { return (source, id) }
            return (source, String(localized: "Unknown"))
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    enum DateFilter: String, CaseIterable, Sendable {
        case all = "All"
        case today = "Today"
        case thisWeek = "This Week"
        case thisMonth = "This Month"

        /// Localized menu title. `rawValue` stays the stable English identifier.
        var displayName: String {
            switch self {
            case .all: String(localized: "All")
            case .today: String(localized: "Today")
            case .thisWeek: String(localized: "This Week")
            case .thisMonth: String(localized: "This Month")
            }
        }

        var startDate: Date? {
            let calendar = Calendar.current
            switch self {
            case .all: return nil
            case .today: return calendar.startOfDay(for: Date())
            case .thisWeek:
                return calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date()))
            case .thisMonth:
                return calendar.date(from: calendar.dateComponents([.year, .month], from: Date()))
            }
        }
    }

    var isActive: Bool {
        !searchText.isEmpty || hasFilters
    }

    /// Whether a type, source or date filter is narrowing the list.
    var hasFilters: Bool {
        !selectedContentTypes.isEmpty || sourceApp != nil || dateFilter != .all
    }

    func updateSearch(_ text: String) {
        // The field writes its text back when it loses focus. Same text, same
        // results: keep the selection (Tab out of the field relies on it).
        guard text != searchText else { return }
        searchText = text
        selectedIndex = nil
        debounceTask?.cancel()
        debounceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            debouncedSearchText = text
        }
    }

    func reset() {
        searchText = ""
        debouncedSearchText = ""
        clearFilters()
        pendingInstantScrollReset = false
        pendingExternalLeadingScroll = false
        debounceTask?.cancel()
    }

    /// Snaps keyboard selection back to the first card while suppressing animated scrolling on presentation.
    /// - Parameter itemCount: Number of currently loaded items; `nil` unconditionally selects `0` when non-empty later.
    func snapSelectionToLeading(itemCount: Int? = nil) {
        if let itemCount, itemCount <= 0 {
            selectedIndex = nil
            pendingInstantScrollReset = false
            return
        }
        if selectedIndex != 0 {
            pendingInstantScrollReset = true
            selectedIndex = 0
        }
    }

    /// Moves keyboard selection to index `0` for the "Scroll to Start" button while letting `PanelCardGrid` drive the scroll animation.
    func selectLeadingForEdgeScrollButton() {
        guard selectedIndex != 0 else { return }
        pendingExternalLeadingScroll = true
        selectedIndex = 0
    }

    /// Consumes and clears the one-shot flag set by `selectLeadingForEdgeScrollButton()`.
    /// - Returns: `true` if `PanelCardGrid` is already animating the scroll back to the leading anchor.
    func consumeExternalLeadingScroll() -> Bool {
        guard pendingExternalLeadingScroll else { return false }
        pendingExternalLeadingScroll = false
        return true
    }

    /// Consumes and clears the one-shot instant scroll flag so subsequent arrow-key moves animate normally.
    /// - Returns: `true` if the latest selection change was an instant leading-edge reset.
    func consumeInstantScrollReset() -> Bool {
        guard pendingInstantScrollReset else { return false }
        pendingInstantScrollReset = false
        return true
    }

    func clearSearch() {
        searchText = ""
        debouncedSearchText = ""
        selectedIndex = nil
        debounceTask?.cancel()
    }

    /// Drops all filters, keeping the search text.
    func clearFilters() {
        selectedContentTypes = []
        sourceApp = nil
        dateFilter = .all
        selectedIndex = nil
    }

    func toggleContentType(_ type: ContentType) {
        if selectedContentTypes.contains(type) {
            selectedContentTypes.remove(type)
        } else {
            selectedContentTypes.insert(type)
        }
        selectedIndex = nil
    }

    func filteredItems(from items: [ClipboardItem]) -> [ClipboardItem] {
        let startDate = dateFilter.startDate
        let contentTypes = selectedContentTypes
        let query = debouncedSearchText

        guard hasFilters || !query.isEmpty else {
            return items
        }

        return items.filter { item in
            matchesActiveCriteria(item, startDate: startDate, query: query)
        }
    }

    /// Queries SwiftData directly with pushed-down predicates and a bounded page size so thousands of
    /// historical clips do not have to be materialized in memory at once.
    /// - Parameters:
    ///   - context: SwiftData context containing `ClipboardItem` records.
    ///   - limit: Maximum number of matching newest-first items to return.
    /// - Returns: Newest-first matching `ClipboardItem` array capped at `limit`.
    func fetchFilteredItems(in context: ModelContext, limit: Int) throws -> [ClipboardItem] {
        guard limit > 0 else { return [] }

        ///Newest-first sort order shared across all history fetches.
        let sortOrder = [SortDescriptor(\ClipboardItem.copiedAt, order: .reverse)]

        // Fast path (~95% of panel opens): no search or filter active -> pure `ORDER BY copiedAt DESC LIMIT N`.
        if !hasFilters && debouncedSearchText.isEmpty {
            var descriptor = FetchDescriptor<ClipboardItem>(sortBy: sortOrder)
            descriptor.fetchLimit = limit
            return try context.fetch(descriptor)
        }

        /// Lower timestamp bound; `.distantPast` acts as an unconditional lower bound when `.all` is active.
        let lowerBound = dateFilter.startDate ?? .distantPast
        /// Active search query after debounce.
        let query = debouncedSearchText
        /// Whether post-fetch refinement is needed for multi-type sets or legacy/unbundled source matching.
        let needsPostFilter = !selectedContentTypes.isEmpty || isNonBundleSourceFilter

        /// Pushed-down SQLite predicate handling date, text search, and bundle ID filtering in native C/SQLite.
        let predicate = buildPushedDownPredicate(lowerBound: lowerBound, query: query)

        if !needsPostFilter {
            var descriptor = FetchDescriptor<ClipboardItem>(predicate: predicate, sortBy: sortOrder)
            descriptor.fetchLimit = limit
            return try context.fetch(descriptor)
        }

        // Cursor-paged scan when secondary filters (content-type set or unbundled source) are combined,
        // stopping as soon as `limit` matching clips are collected without loading the entire table.
        /// Page size per SQLite cursor step during composite filtering.
        let chunkSize = max(limit * 2, Self.initialFetchBatchSize)
        var offset = 0
        var collected: [ClipboardItem] = []
        collected.reserveCapacity(min(limit, Self.initialFetchBatchSize))

        while collected.count < limit {
            var descriptor = FetchDescriptor<ClipboardItem>(predicate: predicate, sortBy: sortOrder)
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = chunkSize
            /// Current SQLite page of candidate clips.
            let batch = try context.fetch(descriptor)
            if batch.isEmpty { break }

            for item in batch where matchesActiveCriteria(item, startDate: dateFilter.startDate, query: query) {
                collected.append(item)
                if collected.count == limit { break }
            }

            if batch.count < chunkSize { break }
            offset += batch.count
        }

        return collected
    }

    /// Whether `sourceApp` requires checking empty/nil bundle fallback rules after the SQLite predicate.
    private var isNonBundleSourceFilter: Bool {
        switch sourceApp {
        case .name, .unknown:
            return true
        case .bundle, nil:
            return false
        }
    }

    /// Builds a compact SwiftData `#Predicate` pushing high-selectivity date, bundle ID, and text search down to SQLite.
    /// - Parameters:
    ///   - lowerBound: Minimum `copiedAt` date.
    ///   - query: Debounced search query string.
    /// - Returns: SQLite-translatable `Predicate<ClipboardItem>`.
    private func buildPushedDownPredicate(lowerBound: Date, query: String) -> Predicate<ClipboardItem> {
        if case .bundle(let bundleID) = sourceApp {
            if query.isEmpty {
                return #Predicate<ClipboardItem> { item in
                    item.copiedAt >= lowerBound && item.sourceAppBundleId == bundleID
                }
            }
            return #Predicate<ClipboardItem> { item in
                item.copiedAt >= lowerBound &&
                item.sourceAppBundleId == bundleID && (
                    item.textContent?.localizedStandardContains(query) == true ||
                    item.userTitle?.localizedStandardContains(query) == true
                )
            }
        }

        if query.isEmpty {
            return #Predicate<ClipboardItem> { item in
                item.copiedAt >= lowerBound
            }
        }

        return #Predicate<ClipboardItem> { item in
            item.copiedAt >= lowerBound && (
                item.textContent?.localizedStandardContains(query) == true ||
                item.userTitle?.localizedStandardContains(query) == true
            )
        }
    }

    /// Evaluates all active filter criteria against a candidate `ClipboardItem`.
    /// - Parameters:
    ///   - item: Candidate clipboard item.
    ///   - startDate: Optional lower date bound from `dateFilter`.
    ///   - query: Active debounced search text.
    /// - Returns: `true` if `item` satisfies every active filter.
    private func matchesActiveCriteria(_ item: ClipboardItem, startDate: Date?, query: String) -> Bool {
        if let sourceApp, SourceApp(item) != sourceApp {
            return false
        }
        if let startDate, item.copiedAt < startDate {
            return false
        }
        if !selectedContentTypes.isEmpty, !selectedContentTypes.contains(item.contentType) {
            return false
        }
        if !query.isEmpty {
            return item.matchesSearchQuery(query)
        }
        return true
    }

    func moveSelection(by offset: Int, maxIndex: Int) {
        guard maxIndex >= 0 else { selectedIndex = nil; return }
        if let current = selectedIndex {
            selectedIndex = max(0, min(current + offset, maxIndex))
        } else {
            selectedIndex = 0
        }
    }

    func ensureSelection(itemCount: Int) {
        guard itemCount > 0 else {
            selectedIndex = nil
            return
        }

        if let current = selectedIndex {
            selectedIndex = max(0, min(current, itemCount - 1))
        } else {
            selectedIndex = 0
        }
    }
}

private extension ClipboardItem {
    func matchesSearchQuery(_ query: String) -> Bool {
        // Source app names are left out: the card doesn't show the app name,
        // so a clip matching only through it (a clip from "Aside" for "a")
        // looked like a wrong result.
        textContent?.localizedStandardContains(query) == true ||
        userTitle?.localizedStandardContains(query) == true
    }
}
