// Manages search text debouncing, filter state, and background SwiftData query execution.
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
    /// Typing debounce interval balancing responsive results with uninterrupted IME composition and keystrokes.
    nonisolated static let searchDebounceDelay: Duration = .milliseconds(220)

    /// Thread-safe value snapshot of active search and filter parameters executed on a background `ModelContext`.
    struct QuerySnapshot: Sendable, Equatable {
        /// Debounced search string.
        let query: String
        /// Optional lower `copiedAt` bound derived from `DateFilter`.
        let startDate: Date?
        /// Optional source-app attribution filter.
        let sourceApp: SourceApp?
        /// Selected content types (empty includes all types).
        let selectedContentTypes: Set<ContentType>
        /// Maximum number of matching items to return.
        let limit: Int

        /// Whether any filter or search string is narrowing the query.
        var hasCriteria: Bool {
            !query.isEmpty || startDate != nil || sourceApp != nil || !selectedContentTypes.isEmpty
        }
    }

    var searchText: String = ""
    var debouncedSearchText: String = ""
    var selectedContentTypes: Set<ContentType> = []
    /// Nil includes every source, including records without attribution.
    var sourceApp: SourceApp?
    var dateFilter: DateFilter = .all
    var selectedIndex: Int? = nil
    /// `true` while waiting for the typing debounce window to settle.
    private(set) var isDebouncing: Bool = false
    /// `true` while an asynchronous background SwiftData search query is in flight.
    private(set) var isExecutingQuery: Bool = false
    /// `true` throughout typing debounce and background query execution so the search field shows a live indicator.
    var isSearching: Bool { isDebouncing || isExecutingQuery }
    /// Suppresses smooth scroll animation when snapping selection back to index `0` before the panel appears.
    var pendingInstantScrollReset: Bool = false
    /// Skips the selection observer's duplicate `scrollTo` when the edge button is already animating to the start anchor.
    var pendingExternalLeadingScroll: Bool = false

    private var debounceTask: Task<Void, Never>?

    /// Bundle identifiers survive renames. Imported clips can have only a name or no attribution.
    enum SourceApp: Hashable, Sendable {
        case bundle(String)
        case name(String)
        case unknown

        /// - Parameter item: A stored clip with its original source metadata.
        nonisolated init(_ item: ClipboardItem) {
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

    /// Whether the user has typed into the search field (including un-debounced draft characters) or set any filter.
    var isActive: Bool {
        !searchText.isEmpty || hasFilters
    }

    /// Whether committed (debounced) search criteria or filters are currently narrowing `CardGridView`.
    /// Observed by `CardGridView` instead of `isActive` so typing keystrokes do not re-render the card grid pre-debounce.
    var hasCommittedCriteria: Bool {
        !debouncedSearchText.isEmpty || hasFilters
    }

    /// Whether a type, source or date filter is narrowing the list.
    var hasFilters: Bool {
        !selectedContentTypes.isEmpty || sourceApp != nil || dateFilter != .all
    }

    /// Updates the live search text with debouncing, keeping `isSearching` active until background results land.
    /// - Parameter text: Raw string from the search `TextField`.
    func updateSearch(_ text: String) {
        // The field writes its text back when it loses focus. Same text, same
        // results: keep the selection (Tab out of the field relies on it).
        guard text != searchText else { return }
        searchText = text
        debounceTask?.cancel()

        // Clearing the field restores the default shelf immediately without waiting for debounce.
        if text.isEmpty {
            isDebouncing = false
            isExecutingQuery = false
            if !debouncedSearchText.isEmpty {
                selectedIndex = nil
                debouncedSearchText = ""
            }
            return
        }

        // Typing back to the already-displayed query cancels the pending debounce cleanly.
        if text == debouncedSearchText {
            isDebouncing = false
            return
        }

        isDebouncing = true
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.searchDebounceDelay)
            guard !Task.isCancelled, let self else { return }
            // Arm `isExecutingQuery` before clearing `isDebouncing` so `isSearching` stays continuous without flicker.
            self.isExecutingQuery = true
            self.isDebouncing = false
            self.selectedIndex = nil
            self.debouncedSearchText = text
        }
    }

    /// Marks the start of an asynchronous search/filter query.
    func beginQueryExecution() {
        isExecutingQuery = true
    }

    /// Marks the completion of an asynchronous search/filter query.
    func finishQueryExecution() {
        isExecutingQuery = false
    }

    func reset() {
        debounceTask?.cancel()
        isDebouncing = false
        isExecutingQuery = false
        searchText = ""
        debouncedSearchText = ""
        clearFilters()
        pendingInstantScrollReset = false
        pendingExternalLeadingScroll = false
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
        debounceTask?.cancel()
        isDebouncing = false
        isExecutingQuery = false
        searchText = ""
        debouncedSearchText = ""
        selectedIndex = nil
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

    /// Captures an immutable `Sendable` snapshot of the current committed search and filter parameters.
    /// - Parameter limit: Maximum number of matching items to fetch.
    /// - Returns: Thread-safe `QuerySnapshot`.
    func makeQuerySnapshot(limit: Int) -> QuerySnapshot {
        QuerySnapshot(
            query: debouncedSearchText,
            startDate: dateFilter.startDate,
            sourceApp: sourceApp,
            selectedContentTypes: selectedContentTypes,
            limit: limit
        )
    }

    func filteredItems(from items: [ClipboardItem]) -> [ClipboardItem] {
        /// Snapshot reflecting current committed filters.
        let snapshot = makeQuerySnapshot(limit: items.count)
        guard snapshot.hasCriteria else {
            return items
        }

        return items.filter { item in
            Self.matchesCriteria(item, snapshot: snapshot)
        }
    }

    /// Synchronously queries SwiftData on the caller's `ModelContext` (used for instant first-frame loads and tests).
    /// - Parameters:
    ///   - context: SwiftData context containing `ClipboardItem` records.
    ///   - limit: Maximum number of matching newest-first items to return.
    /// - Returns: Newest-first matching `ClipboardItem` array capped at `limit`.
    func fetchFilteredItems(in context: ModelContext, limit: Int) throws -> [ClipboardItem] {
        try Self.executeQuery(makeQuerySnapshot(limit: limit), in: context)
    }

    /// Runs a search/filter snapshot asynchronously on an isolated background `ModelContext` so full-text SQLite
    /// scans never block keystrokes or IME input on `@MainActor`.
    /// - Parameters:
    ///   - snapshot: Immutable query specification to execute.
    ///   - container: Shared `ModelContainer` spawning the background read context.
    /// - Returns: Ordered `PersistentIdentifier` list of matching records capped at `snapshot.limit`.
    nonisolated static func fetchMatchingIDsInBackground(
        snapshot: QuerySnapshot,
        container: ModelContainer
    ) async throws -> [PersistentIdentifier] {
        try await Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            /// Dedicated read-only background context isolated from `@MainActor` UI rendering.
            let backgroundContext = ModelContext(container)
            backgroundContext.autosaveEnabled = false
            /// Matching items fetched off the main thread.
            let matches = try executeQuery(snapshot, in: backgroundContext, checkCancellation: true)
            try Task.checkCancellation()
            return matches.map(\.persistentModelID)
        }.value
    }

    /// Executes `snapshot` against `context` using pushed-down SQLite predicates and cursor pagination.
    /// - Parameters:
    ///   - snapshot: Immutable query specification.
    ///   - context: Target `ModelContext` (main or background).
    ///   - checkCancellation: Checks `Task.checkCancellation()` between cursor pages when running asynchronously.
    /// - Returns: Newest-first matching `ClipboardItem` array capped at `snapshot.limit`.
    nonisolated static func executeQuery(
        _ snapshot: QuerySnapshot,
        in context: ModelContext,
        checkCancellation: Bool = false
    ) throws -> [ClipboardItem] {
        guard snapshot.limit > 0 else { return [] }

        /// Newest-first sort order shared across all history fetches.
        let sortOrder = [SortDescriptor(\ClipboardItem.copiedAt, order: .reverse)]

        // Fast path (~95% of panel opens): no search or filter active -> pure `ORDER BY copiedAt DESC LIMIT N`.
        if !snapshot.hasCriteria {
            var descriptor = FetchDescriptor<ClipboardItem>(sortBy: sortOrder)
            descriptor.fetchLimit = snapshot.limit
            return try context.fetch(descriptor)
        }

        /// Lower timestamp bound; `.distantPast` acts as an unconditional lower bound when `.all` is active.
        let lowerBound = snapshot.startDate ?? .distantPast
        /// Whether post-fetch refinement is needed for multi-type sets or legacy/unbundled source matching.
        let needsPostFilter = !snapshot.selectedContentTypes.isEmpty || isNonBundleSource(snapshot.sourceApp)

        /// Pushed-down SQLite predicate handling date, text search, and bundle ID filtering in native C/SQLite.
        let predicate = buildPushedDownPredicate(
            lowerBound: lowerBound,
            query: snapshot.query,
            sourceApp: snapshot.sourceApp
        )

        if !needsPostFilter {
            var descriptor = FetchDescriptor<ClipboardItem>(predicate: predicate, sortBy: sortOrder)
            descriptor.fetchLimit = snapshot.limit
            return try context.fetch(descriptor)
        }

        // Cursor-paged scan when secondary filters (content-type set or unbundled source) are combined,
        // stopping as soon as `limit` matching clips are collected without loading the entire table.
        /// Page size per SQLite cursor step during composite filtering.
        let chunkSize = max(snapshot.limit * 2, Self.initialFetchBatchSize)
        var offset = 0
        var collected: [ClipboardItem] = []
        collected.reserveCapacity(min(snapshot.limit, Self.initialFetchBatchSize))

        while collected.count < snapshot.limit {
            if checkCancellation {
                try Task.checkCancellation()
            }
            var descriptor = FetchDescriptor<ClipboardItem>(predicate: predicate, sortBy: sortOrder)
            descriptor.fetchOffset = offset
            descriptor.fetchLimit = chunkSize
            /// Current SQLite page of candidate clips.
            let batch = try context.fetch(descriptor)
            if batch.isEmpty { break }

            for item in batch where matchesCriteria(item, snapshot: snapshot) {
                collected.append(item)
                if collected.count == snapshot.limit { break }
            }

            if batch.count < chunkSize { break }
            offset += batch.count
        }

        return collected
    }

    /// Whether `sourceApp` requires checking empty/nil bundle fallback rules after the SQLite predicate.
    /// - Parameter sourceApp: Optional source filter value.
    private nonisolated static func isNonBundleSource(_ sourceApp: SourceApp?) -> Bool {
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
    ///   - sourceApp: Optional source attribution filter.
    /// - Returns: SQLite-translatable `Predicate<ClipboardItem>`.
    private nonisolated static func buildPushedDownPredicate(
        lowerBound: Date,
        query: String,
        sourceApp: SourceApp?
    ) -> Predicate<ClipboardItem> {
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

    /// Evaluates all active filter criteria in `snapshot` against a candidate `ClipboardItem`.
    /// - Parameters:
    ///   - item: Candidate clipboard item.
    ///   - snapshot: Immutable query specification.
    /// - Returns: `true` if `item` satisfies every active filter.
    private nonisolated static func matchesCriteria(_ item: ClipboardItem, snapshot: QuerySnapshot) -> Bool {
        if let sourceApp = snapshot.sourceApp, SourceApp(item) != sourceApp {
            return false
        }
        if let startDate = snapshot.startDate, item.copiedAt < startDate {
            return false
        }
        if !snapshot.selectedContentTypes.isEmpty,
           !snapshot.selectedContentTypes.contains(ContentType(rawValue: item.contentTypeRaw) ?? .unknown) {
            return false
        }
        if !snapshot.query.isEmpty {
            return item.matchesSearchQuery(snapshot.query)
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
    nonisolated func matchesSearchQuery(_ query: String) -> Bool {
        // Source app names are left out: the card doesn't show the app name,
        // so a clip matching only through it (a clip from "Aside" for "a")
        // looked like a wrong result.
        textContent?.localizedStandardContains(query) == true ||
        userTitle?.localizedStandardContains(query) == true
    }
}
