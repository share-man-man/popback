// Modified for Popback on 2026-11-27. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

private enum DroppedClipResult {
    case added(String)
    case alreadyAdded(String)
    case missing
}

struct NavigationBarView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Pinboard.displayOrder) private var pinboards: [Pinboard]

    /// Cached availability of at least one unpinned history clip for the trash button, updated via lightweight `COUNT(*)`.
    @State private var hasClearableHistory = false

    @State private var isAddingPinboard = false
    /// Prefilled title passed into the create-pinboard popover.
    @State private var newPinboardName = ""
    /// Suggested preset color passed into the create-pinboard popover.
    @State private var newPinboardColor: PinboardColor = .terracotta
    /// Identifier of the pinboard currently open in the edit popover, if any.
    @State private var editingPinboardID: UUID?
    @State private var deletingPinboard: Pinboard?
    @State private var targetedPinboardID: UUID?
    /// The pinboard tab being dragged to a new position (#3).
    @State private var draggingPinboardID: UUID?
    /// Where the dragged tab would land: an accent bar before or after a tab.
    @State private var tabDropIndicator: TabDropIndicator?
    /// Width of the divider and action buttons on the right. The same width is
    /// reserved on the left so the search field and tabs sit in the middle.
    @State private var trailingGroupWidth: CGFloat = 0
    /// Natural width of all tabs. The tab row is no wider than this, so a
    /// short row stays centered instead of stretching to the right.
    @State private var tabContentWidth: CGFloat = .infinity
    /// A snapshot of clips included in the clear-history confirmation.
    @State private var pendingClearIDs: Set<UUID> = []
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        navigationBar
        .frame(height: DesignTokens.Nav.height)
        .onAppear {
            appState.orderedPinboardIDs = pinboards.map(\.id)
            let openSettings = openSettings
            appState.openSettingsAction = { openSettings() }
            refreshClearableHistoryState()
        }
        .onChange(of: appState.panelPresentationID) { _, _ in
            refreshClearableHistoryState()
        }
        .onChange(of: appState.selectedTab) { _, newTab in
            if newTab == .history {
                refreshClearableHistoryState()
            }
        }
        .onChange(of: appState.historyRevision) { _, _ in
            guard appState.panelController.isVisible else { return }
            refreshClearableHistoryState()
        }
        .onChange(of: pinboards.map(\.id)) { _, ids in
            appState.orderedPinboardIDs = ids
        }
        .onChange(of: isAnyPinboardEditorOpen) { _, isOpen in
            if isOpen {
                appState.panelController.beginPinboardEditorPresentation()
            } else {
                appState.panelController.endPinboardEditorPresentation()
            }
        }
        .onChange(of: appState.isPinboardEditorPresented) { _, isPresented in
            // Dismiss local popover bindings when the panel hides externally.
            if !isPresented, isAnyPinboardEditorOpen {
                isAddingPinboard = false
                editingPinboardID = nil
            }
        }
        .onChange(of: appState.clearHistoryRequested) { _, newValue in
            if newValue {
                appState.clearHistoryRequested = false
                requestClearHistory()
            }
        }
        .modifier(ClearHistoryConfirmation(selectedIDs: $pendingClearIDs))
        .alert("Delete Pinboard?", isPresented: .init(
            get: { deletingPinboard != nil },
            set: { if !$0 { deletingPinboard = nil } }
        )) {
            Button("Cancel", role: .cancel) { deletingPinboard = nil }
            Button("Delete Pinboard", role: .destructive) {
                if let deletingPinboard {
                    deletePinboard(deletingPinboard)
                }
                deletingPinboard = nil
            }
        } message: {
            Text("This removes the pinboard only. The clips stay in clipboard history.")
        }
    }

    /// Whether either the create or edit pinboard popover is currently open.
    private var isAnyPinboardEditorOpen: Bool {
        isAddingPinboard || editingPinboardID != nil
    }

    // MARK: - Navigation Bar (default state)

    private var navigationBar: some View {
        HStack(spacing: DesignTokens.Nav.itemSpacing) {
            // Mirrors the trailing group so the middle group is centered on
            // the panel, not on the space left of the action buttons.
            Color.clear
                .frame(width: trailingGroupWidth, height: 1)

            Spacer(minLength: 0)

            searchField

            toolbarDivider

            // The add button follows the last tab, where the new pinboard
            // will appear. It sits outside the scrolling row so it stays in
            // view however many pinboards there are.
            HStack(spacing: 4) {
                tabGroup
                    .frame(
                        minWidth: min(DesignTokens.Nav.tabGroupMinWidth, tabContentWidth),
                        maxWidth: tabContentWidth
                    )
                    .layoutPriority(1)

                newPinboardButton
            }
            .layoutPriority(1)

            Spacer(minLength: 0)

            HStack(spacing: DesignTokens.Nav.itemSpacing) {
                toolbarDivider

                actionGroup
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { trailingGroupWidth = $0 }
        }
        .padding(.horizontal, DesignTokens.Nav.horizontalPadding)
    }

    private var tabGroup: some View {
        ScrollViewReader { proxy in
            EdgeFadingHorizontalScrollView(fadeWidth: DesignTokens.Nav.tabEdgeFadeWidth) {
                HStack(spacing: 4) {
                    navTab(
                        label: String(localized: "History"),
                        leading: .icon("clock"),
                        isActive: appState.selectedTab == .history,
                        shortcutNumber: 1
                    ) {
                        appState.panelController.selectTab(.history)
                    }
                    .id(PanelTab.history)
                    .help("History (⌘1)")

                    if !pinboards.isEmpty {
                        Divider()
                            .frame(height: 18)
                            .padding(.horizontal, 2)
                    }

                    ForEach(Array(pinboards.enumerated()), id: \.element.id) { index, pinboard in
                        navTab(
                            label: pinboard.name,
                            leading: .dot(pinboard.color),
                            isActive: appState.selectedTab == .pinboard(pinboard.id),
                            isDropTargeted: targetedPinboardID == pinboard.id,
                            shortcutNumber: index + 2 <= 9 ? index + 2 : nil
                        ) {
                            appState.panelController.selectTab(.pinboard(pinboard.id))
                        }
                        .id(PanelTab.pinboard(pinboard.id))
                        .help(PanelTabShortcut.hint(at: index + 1).map { "\(pinboard.name) (\($0))" } ?? pinboard.name)
                        .popover(
                            isPresented: editPopoverBinding(for: pinboard),
                            attachmentAnchor: .rect(.bounds),
                            arrowEdge: .top
                        ) {
                            PinboardEditorPopover(
                                initialName: pinboard.name,
                                initialColor: pinboard.color,
                                confirmTitle: "Save",
                                onSave: { updatedName, updatedColor in
                                    updatePinboard(pinboard, name: updatedName, color: updatedColor)
                                    editingPinboardID = nil
                                },
                                onCancel: {
                                    editingPinboardID = nil
                                }
                            )
                        }
                        .onDrag {
                            draggingPinboardID = pinboard.id
                            let provider = NSItemProvider()
                            provider.registerDataRepresentation(
                                forTypeIdentifier: UTType.popbackPinboardTab.identifier,
                                visibility: .ownProcess
                            ) { [id = pinboard.id] completion in
                                completion(id.uuidString.data(using: .utf8), nil)
                                return nil
                            }
                            return provider
                        }
                        .onDrop(
                            of: [.popbackPinboardTab, .popbackClipboardItemID, .text, .url, .fileURL, .image, .data, .item],
                            delegate: PinboardTabDropDelegate(
                                pinboardID: pinboard.id,
                                draggingPinboardID: $draggingPinboardID,
                                targetedPinboardID: $targetedPinboardID,
                                indicator: $tabDropIndicator,
                                landingEdge: landingEdge(on:),
                                moveTab: moveDraggedTab(to:),
                                dropClips: { providers in addDroppedClip(from: providers, to: pinboard.id) }
                            )
                        )
                        .overlay(alignment: tabDropIndicator?.edge == .trailing ? .trailing : .leading) {
                            if tabDropIndicator?.pinboardID == pinboard.id {
                                RoundedRectangle(cornerRadius: 1, style: .continuous)
                                    .fill(DesignTokens.Brand.accent(for: colorScheme))
                                    .frame(width: 2, height: 20)
                                    .offset(x: tabDropIndicator?.edge == .trailing ? 3 : -3)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay {
                            PinboardTabContextMenuOverlay(
                                onEdit: {
                                    isAddingPinboard = false
                                    editingPinboardID = pinboard.id
                                },
                                onDelete: {
                                    deletingPinboard = pinboard
                                }
                            )
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tabContentWidth = $0 }
            }
            .onChange(of: appState.selectedTab) { _, tab in
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(tab, anchor: .center)
                }
            }
        }
    }

    private var newPinboardButton: some View {
        NavIconButton(
            icon: "plus",
            iconSize: 12,
            colorScheme: colorScheme
        ) {
            editingPinboardID = nil
            newPinboardName = nextPinboardName()
            newPinboardColor = PinboardColor.nextSuggested(avoiding: pinboards.map(\.color))
            isAddingPinboard = true
        }
        .help("New Pinboard")
        .popover(
            isPresented: $isAddingPinboard,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .top
        ) {
            PinboardEditorPopover(
                initialName: newPinboardName,
                initialColor: newPinboardColor,
                confirmTitle: "Create",
                onSave: { name, color in
                    createPinboard(name: name, color: color)
                    isAddingPinboard = false
                },
                onCancel: {
                    isAddingPinboard = false
                }
            )
        }
    }

    private var actionGroup: some View {
        HStack(spacing: 4) {
            optionsMenuButton

            // Always present, only disabled outside History: hiding it would
            // narrow this group and shift the centered search field and tabs.
            NavIconButton(
                icon: "trash",
                iconSize: 13,
                colorScheme: colorScheme
            ) {
                requestClearHistory()
            }
            .disabled(!canClearHistory)
            .opacity(canClearHistory ? 1 : 0.45)
            .help(clearHistoryHelp)
        }
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10))
            .frame(width: 1, height: 20)
    }

    // MARK: - Search Field

    private var searchField: some View {
        /// Whether a search debounce or background SQLite scan is currently active.
        let isSearching = appState.searchState.isSearching

        return HStack(spacing: 7) {
            // Fixed square icon slot prevents text shifting when swapping the magnifier for the loading indicator.
            ZStack {
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.72)
                        .transition(.opacity)
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(
                            isSearchFocused
                                ? AnyShapeStyle(DesignTokens.Brand.accent(for: colorScheme))
                                : AnyShapeStyle(.tertiary)
                        )
                        .transition(.opacity)
                }
            }
            .frame(width: DesignTokens.Nav.leadingSlotSize, height: DesignTokens.Nav.leadingSlotSize)
            .animation(.easeOut(duration: 0.12), value: isSearching)

            TextField("Search clipboard...", text: searchTextBinding)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(DesignTokens.Nav.activeTextColor(for: colorScheme))
                .focused($isSearchFocused)

            if !appState.searchState.searchText.isEmpty {
                Button {
                    appState.searchState.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }

            // Filters narrow the same list the search does, so they live in
            // the field rather than in the options menu at the far right.
            FilterMenuButton()
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(width: DesignTokens.Nav.searchWidth, height: DesignTokens.Nav.tabHeight)
        .background(DesignTokens.Nav.searchBackground(for: colorScheme))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Nav.tabCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Nav.tabCornerRadius, style: .continuous)
                .strokeBorder(
                    isSearching
                        ? DesignTokens.Brand.accent(for: colorScheme).opacity(colorScheme == .dark ? 0.42 : 0.34)
                        : (isSearchFocused
                            ? Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.14)
                            : Color.white.opacity(colorScheme == .dark ? 0.08 : 0.07)),
                    lineWidth: 0.75
                )
        )
        .animation(.easeOut(duration: 0.14), value: isSearching)
    }

    // MARK: - Tab Component

    /// Builds a navigation tab showing either a system symbol (History) or a colored dot (Pinboard).
    /// - Parameters:
    ///   - label: Visible tab title.
    ///   - leading: Leading glyph or pinboard color dot.
    ///   - isActive: Whether this tab is currently selected.
    ///   - isDropTargeted: Whether a clip drag is hovering over this tab.
    ///   - shortcutNumber: Numeric ⌘-shortcut badge shown while ⌘ is held.
    ///   - action: Callback invoked on tap.
    private func navTab(
        label: String,
        leading: NavTabLeading,
        isActive: Bool,
        isDropTargeted: Bool = false,
        shortcutNumber: Int? = nil,
        action: @escaping () -> Void
    ) -> some View {
        NavTabButton(
            label: label,
            leading: leading,
            isActive: isActive,
            isDropTargeted: isDropTargeted,
            shortcutNumber: appState.showsTabShortcutHints ? shortcutNumber : nil,
            colorScheme: colorScheme,
            action: action
        )
    }

    /// Creates a popover presentation binding scoped to a specific pinboard tab.
    /// - Parameter pinboard: Pinboard associated with the tab.
    /// - Returns: Binding reflecting whether `pinboard` is currently being edited.
    private func editPopoverBinding(for pinboard: Pinboard) -> Binding<Bool> {
        Binding(
            get: { editingPinboardID == pinboard.id },
            set: { isPresented in
                if !isPresented, editingPinboardID == pinboard.id {
                    editingPinboardID = nil
                }
            }
        )
    }

    // MARK: - Bindings & Actions

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { appState.searchState.searchText },
            set: { appState.searchState.updateSearch($0) }
        )
    }

    private var optionsMenuButton: some View {
        OptionsMenuButton(colorScheme: colorScheme)
    }

    /// Whether the trash button clears anything: only on the History tab,
    /// and only when there is unpinned history.
    private var canClearHistory: Bool {
        appState.selectedTab == .history && hasClearableHistory
    }

    /// Tooltip for the trash button, saying why it is disabled when it is.
    private var clearHistoryHelp: String {
        if appState.selectedTab != .history {
            return String(localized: "Switch to History to clear it")
        }
        return !hasClearableHistory
            ? String(localized: "No unpinned history to clear")
            : String(localized: "Clear Clipboard History")
    }

    /// Updates `hasClearableHistory` with a lightweight SQLite count query instead of loading all clips.
    private func refreshClearableHistoryState() {
        hasClearableHistory = HistoryRetention.hasClearableItems(in: modelContext)
    }

    /// A tab dragged leftward lands before the tab under the pointer, one
    /// dragged rightward after it, so every gap is reachable. nil over itself.
    private func landingEdge(on target: UUID) -> HorizontalEdge? {
        guard let dragged = draggingPinboardID, dragged != target,
              let from = pinboards.firstIndex(where: { $0.id == dragged }),
              let to = pinboards.firstIndex(where: { $0.id == target }) else { return nil }
        return to < from ? .leading : .trailing
    }

    /// Moves the dragged tab to `target`'s position and saves the order.
    /// Tabs don't shuffle while dragging (a moving tab slid out from under
    /// the pointer and swapped back); the accent bar shows the landing spot.
    private func moveDraggedTab(to target: UUID) {
        guard let dragged = draggingPinboardID, dragged != target else { return }
        var order = pinboards
        guard let from = order.firstIndex(where: { $0.id == dragged }),
              let to = order.firstIndex(where: { $0.id == target }) else { return }
        order.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        withAnimation(.easeInOut(duration: 0.18)) {
            for (index, pinboard) in order.enumerated() where pinboard.displayOrder != index {
                pinboard.displayOrder = index
            }
            try? modelContext.save()
        }
        appState.orderedPinboardIDs = order.map(\.id)
    }

    /// Creates and selects a new pinboard using the user's chosen name and preset color.
    /// - Parameters:
    ///   - rawName: Name entered in the create popover.
    ///   - color: Selected preset dot color.
    private func createPinboard(name rawName: String, color: PinboardColor) {
        /// Whitespace-trimmed user input.
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        /// Final unique pinboard title.
        let name = trimmed.isEmpty ? nextPinboardName() : uniquePinboardName(preferred: trimmed)
        /// Appended horizontal display order.
        let nextOrder = (pinboards.map(\.displayOrder).max() ?? -1) + 1
        /// Persisted pinboard carrying its chosen preset color token.
        let pinboard = Pinboard(name: name, displayOrder: nextOrder, colorName: color.rawValue)
        modelContext.insert(pinboard)
        try? modelContext.save()
        newPinboardName = ""
        // Keep shortcut positions current until @Query publishes the insert.
        appState.orderedPinboardIDs = pinboards.filter { $0.id != pinboard.id }.map(\.id) + [pinboard.id]
        appState.panelController.selectTab(.pinboard(pinboard.id))
    }

    /// Updates an existing pinboard's title and preset color in SwiftData.
    /// - Parameters:
    ///   - pinboard: Pinboard record to mutate.
    ///   - rawName: Updated name submitted from the edit popover.
    ///   - color: Updated preset color submitted from the edit popover.
    private func updatePinboard(_ pinboard: Pinboard, name rawName: String, color: PinboardColor) {
        /// Validated non-empty pinboard title.
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pinboard.name = trimmed
        pinboard.color = color
        try? modelContext.save()
    }

    /// Loads clearable clip IDs on demand only when the user actually triggers Clear History.
    private func requestClearHistory() {
        if let items = try? HistoryRetention.clearableItems(in: modelContext) {
            pendingClearIDs = Set(items.map(\.id))
        }
    }

    private func addDroppedClip(from providers: [NSItemProvider], to pinboardId: UUID) -> Bool {
        if let draggedID = appState.draggedClipboardItemID {
            dropClip(itemId: draggedID, on: pinboardId)
            targetedPinboardID = nil
            appState.finishClipboardDrag()
            return true
        }

        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.popbackClipboardItemID.identifier)
        }) else {
            return false
        }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.popbackClipboardItemID.identifier) { data, _ in
            guard
                let data,
                let idString = String(data: data, encoding: .utf8),
                let itemId = UUID(uuidString: idString)
            else { return }

            Task { @MainActor in
                dropClip(itemId: itemId, on: pinboardId)
                targetedPinboardID = nil
                appState.finishClipboardDrag()
            }
        }

        return true
    }

    /// A card from another pinboard moves; one from History is added.
    private func dropClip(itemId: UUID, on pinboardId: UUID) {
        guard !appState.dropDraggedPinboardEntry(clipID: itemId, on: pinboardId) else { return }
        showDropResult(addClip(itemId: itemId, toPinboard: pinboardId))
    }

    private func addClip(itemId: UUID, toPinboard pinboardId: UUID) -> DroppedClipResult {
        /// Single-row lookup by UUID so NavigationBarView never holds the full history table in memory.
        var itemDescriptor = FetchDescriptor<ClipboardItem>(
            predicate: #Predicate { $0.id == itemId }
        )
        itemDescriptor.fetchLimit = 1
        guard
            let item = try? modelContext.fetch(itemDescriptor).first,
            let pinboard = pinboards.first(where: { $0.id == pinboardId })
        else {
            return .missing
        }

        let alreadyAdded = pinboard.entries.contains { $0.clipboardItem?.id == itemId }
        guard !alreadyAdded else { return .alreadyAdded(pinboard.name) }

        let nextOrder = (pinboard.entries.map(\.displayOrder).max() ?? -1) + 1
        let entry = PinboardEntry(clipboardItem: item, pinboard: pinboard, displayOrder: nextOrder)
        modelContext.insert(entry)
        item.isPinned = true
        try? modelContext.save()
        appState.bumpHistoryRevision()
        return .added(pinboard.name)
    }

    private func showDropResult(_ result: DroppedClipResult) {
        switch result {
        case .added(let name):
            appState.showToast(String(localized: "Added to \(name)"))
        case .alreadyAdded(let name):
            appState.showToast(String(localized: "Already in \(name)"), systemImage: "checkmark.circle")
        case .missing:
            appState.showToast(String(localized: "Could not add clip"), systemImage: "exclamationmark.triangle.fill")
        }
    }

    private func nextPinboardName() -> String {
        uniquePinboardName(preferred: String(localized: "Pinboard"))
    }

    private func uniquePinboardName(preferred: String) -> String {
        let existingNames = Set(pinboards.map(\.name))
        guard existingNames.contains(preferred) else { return preferred }

        var index = 2
        while existingNames.contains("\(preferred) \(index)") {
            index += 1
        }
        return "\(preferred) \(index)"
    }

    private func deletePinboard(_ pinboard: Pinboard) {
        if editingPinboardID == pinboard.id {
            editingPinboardID = nil
        }
        if appState.selectedTab == .pinboard(pinboard.id) {
            appState.panelController.selectTab(.history)
        }
        appState.orderedPinboardIDs.removeAll { $0 == pinboard.id }
        modelContext.delete(pinboard)
        try? modelContext.save()
    }
}

// MARK: - NavTabButton (extracted for @State hover)

/// Leading visual marker for a navigation bar tab.
private enum NavTabLeading {
    /// SF Symbol used for system tabs such as History.
    case icon(String)
    /// Curated color dot representing a user pinboard.
    case dot(PinboardColor)
}

private struct NavTabButton: View {
    let label: String
    let leading: NavTabLeading
    let isActive: Bool
    let isDropTargeted: Bool
    /// Shown in place of the leading icon or dot while ⌘ is held (#53).
    let shortcutNumber: Int?
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    /// Pinboard preset color when this tab represents a pinboard, otherwise `nil`.
    private var pinboardColor: PinboardColor? {
        if case .dot(let color) = leading { return color }
        return nil
    }

    /// Capsule background adapting to drop targeting, active selection, and hover.
    private var tabBackground: Color {
        if isDropTargeted {
            return pinboardColor?.tabDropBackground(for: colorScheme)
                ?? DesignTokens.Brand.accent(for: colorScheme).opacity(colorScheme == .dark ? 0.24 : 0.16)
        }
        if isActive {
            return pinboardColor?.tabSelectedBackground(for: colorScheme)
                ?? DesignTokens.Nav.activeBackground(for: colorScheme)
        }
        if isHovered {
            return DesignTokens.Nav.activeBackground(for: colorScheme)
        }
        return Color.clear
    }

    /// Stroke highlight drawn when a dragged clip targets this tab.
    private var tabBorder: Color {
        guard isDropTargeted else { return Color.clear }
        return pinboardColor?.tabDropBorder(for: colorScheme)
            ?? DesignTokens.Brand.accent(for: colorScheme).opacity(0.7)
    }

    var body: some View {
        // A tap gesture rather than a Button: a Button keeps the mouse and a
        // pinboard tab could never start a drag to reorder it (#3).
        tabLabel
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
            .onHover { isHovered = $0 }
            .animation(.easeInOut(duration: 0.15), value: isHovered)
            .animation(.easeInOut(duration: 0.15), value: isActive)
            .animation(.easeInOut(duration: 0.12), value: isDropTargeted)
            .animation(.easeOut(duration: 0.1), value: shortcutNumber)
    }

    private var tabLabel: some View {
        HStack(spacing: 5) {
            // Fixed square slot keeps tab widths stable when ⌘ swaps the dot/icon for a number badge.
            ZStack {
                leadingMarker
                    .opacity(shortcutNumber == nil ? 1 : 0)

                if let shortcutNumber {
                    Text(verbatim: "\(shortcutNumber)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .frame(
                            width: DesignTokens.Nav.leadingSlotSize,
                            height: DesignTokens.Nav.leadingSlotSize
                        )
                        .background(
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .strokeBorder(.foreground.opacity(0.55), lineWidth: 1)
                        )
                        .transition(.opacity)
                }
            }
            .frame(
                width: DesignTokens.Nav.leadingSlotSize,
                height: DesignTokens.Nav.leadingSlotSize
            )

            Text(label)
                .font(isActive ? DesignTokens.Nav.activeFont : DesignTokens.Nav.inactiveFont)
                .lineLimit(1)
        }
        .foregroundStyle(
            isActive
                ? DesignTokens.Nav.activeTextColor(for: colorScheme)
                : DesignTokens.Nav.inactiveTextColor(for: colorScheme)
        )
        .padding(.horizontal, 10)
        .frame(height: DesignTokens.Nav.tabHeight)
        .background(tabBackground)
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Nav.tabCornerRadius, style: .continuous)
                .strokeBorder(tabBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Nav.tabCornerRadius, style: .continuous))
    }

    /// Leading SF Symbol or pinboard color dot centered inside the fixed leading slot.
    @ViewBuilder
    private var leadingMarker: some View {
        switch leading {
        case .icon(let symbolName):
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .medium))
        case .dot(let color):
            Circle()
                .fill(color.color(for: colorScheme))
                .frame(width: DesignTokens.Nav.dotSize, height: DesignTokens.Nav.dotSize)
                .overlay(
                    Circle()
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.10),
                            lineWidth: 0.5
                        )
                )
        }
    }
}

// MARK: - NavIconButton (icon-only button with hover)

private struct NavIconButton: View {
    let icon: String
    let iconSize: CGFloat
    let colorScheme: ColorScheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(DesignTokens.Nav.inactiveTextColor(for: colorScheme))
                .frame(width: 28, height: DesignTokens.Nav.tabHeight)
                .background(
                    isHovered
                        ? DesignTokens.Nav.activeBackground(for: colorScheme)
                        : Color.clear
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeInOut(duration: 0.15), value: isHovered)
    }
}

// MARK: - OptionsMenuButton (NSMenu-based for proper centering)

private struct OptionsMenuButton: View {
    let colorScheme: ColorScheme

    @State private var isHovered = false

    var body: some View {
        NavIconButton(
            icon: "ellipsis",
            iconSize: 14,
            colorScheme: colorScheme
        ) {
            showMenu()
        }
    }

    private func showMenu() {
        let menu = NSMenu()

        // The same setting as Settings > Pasting, surfaced where pasting
        // happens (#49), with the one-off Shift switch spelled out below it.
        let plainTextItem = NSMenuItem(title: String(localized: "Always Paste as Plain Text"), action: nil, keyEquivalent: "")
        plainTextItem.state = UserDefaults.standard.bool(forKey: PasteService.alwaysPlainTextDefaultsKey) ? .on : .off
        plainTextItem.target = MenuActionTarget.shared
        plainTextItem.representedObject = MenuAction.toggleAlwaysPlainText
        plainTextItem.action = #selector(MenuActionTarget.performAction(_:))
        menu.addItem(plainTextItem)
        let shiftHint = NSMenuItem(title: String(localized: "Hold \u{21e7} while pasting to switch for a single paste."), action: nil, keyEquivalent: "")
        shiftHint.isEnabled = false
        menu.addItem(shiftHint)

        // A way to Settings that doesn't need the menu bar icon (#25).
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: String(localized: "Settings..."), action: nil, keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = .command
        settingsItem.target = MenuActionTarget.shared
        settingsItem.representedObject = MenuAction.openSettings(AppState.shared)
        settingsItem.action = #selector(MenuActionTarget.performAction(_:))
        menu.addItem(settingsItem)

        // Show menu at mouse location
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

// MARK: - History filters

private struct FilterMenuButton: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext

    private var searchState: SearchState { appState.searchState }

    @State private var isHovered = false

    var body: some View {
        Button {
            showMenu()
        } label: {
            Image(systemName: searchState.hasFilters
                ? "line.3.horizontal.decrease.circle.fill"
                : "line.3.horizontal.decrease.circle")
                .font(.system(size: 14, weight: .medium))
                // Accent while a filter is on, so a narrowed list never
                // looks like missing history.
                .foregroundStyle(
                    searchState.hasFilters
                        ? AnyShapeStyle(DesignTokens.Brand.accent(for: colorScheme))
                        : AnyShapeStyle(.secondary)
                )
                .frame(width: 22, height: 22)
                .background(
                    isHovered ? Color.primary.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(searchState.hasFilters ? String(localized: "Filters On") : String(localized: "Filter"))
    }

    private func showMenu() {
        let menu = NSMenu()

        // Filter by Type submenu
        let typeMenu = NSMenu()
        for type in ContentType.allCases {
            let item = NSMenuItem(title: type.displayName, action: nil, keyEquivalent: "")
            if searchState.selectedContentTypes.contains(type) {
                item.state = .on
            }
            item.target = MenuActionTarget.shared
            item.representedObject = MenuAction.toggleContentType(type, searchState)
            item.action = #selector(MenuActionTarget.performAction(_:))
            typeMenu.addItem(item)
        }
        let typeMenuItem = NSMenuItem(title: String(localized: "Filter by Type"), action: nil, keyEquivalent: "")
        typeMenuItem.submenu = typeMenu
        menu.addItem(typeMenuItem)

        // The All choice clears just the source, preserving the date and type selections.
        let sourceMenu = NSMenu()
        sourceMenu.addItem(sourceItem(nil, title: String(localized: "All")))
        /// Projected fetch reading only source attribution columns on demand when the filter menu opens.
        var sourceDescriptor = FetchDescriptor<ClipboardItem>(
            sortBy: [SortDescriptor(\.copiedAt, order: .reverse)]
        )
        sourceDescriptor.propertiesToFetch = [\.sourceAppBundleId, \.sourceAppName, \.copiedAt]
        /// History items queried lazily for source menu construction.
        let sampledItems = (try? modelContext.fetch(sourceDescriptor)) ?? []
        for option in SearchState.sourceOptions(from: sampledItems) {
            sourceMenu.addItem(sourceItem(option.source, title: option.title))
        }
        /// A distinct submenu keeps source names out of ordinary text matching.
        let sourceMenuItem = NSMenuItem(title: String(localized: "Filter by Source App"), action: nil, keyEquivalent: "")
        sourceMenuItem.submenu = sourceMenu
        menu.addItem(sourceMenuItem)

        // Filter by Date submenu
        let dateMenu = NSMenu()
        for filter in SearchState.DateFilter.allCases {
            let item = NSMenuItem(title: filter.displayName, action: nil, keyEquivalent: "")
            if searchState.dateFilter == filter {
                item.state = .on
            }
            item.target = MenuActionTarget.shared
            item.representedObject = MenuAction.setDateFilter(filter, searchState)
            item.action = #selector(MenuActionTarget.performAction(_:))
            dateMenu.addItem(item)
        }
        let dateMenuItem = NSMenuItem(title: String(localized: "Filter by Date"), action: nil, keyEquivalent: "")
        dateMenuItem.submenu = dateMenu
        menu.addItem(dateMenuItem)

        if searchState.hasFilters {
            menu.addItem(.separator())
            let clearItem = NSMenuItem(title: String(localized: "Clear Filters"), action: nil, keyEquivalent: "")
            clearItem.target = MenuActionTarget.shared
            clearItem.representedObject = MenuAction.clearFilters(searchState)
            clearItem.action = #selector(MenuActionTarget.performAction(_:))
            menu.addItem(clearItem)
        }

        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    /// - Parameters:
    ///   - source: The source identity, or nil for all sources.
    ///   - title: Readable app name, falling back to the bundle ID.
    private func sourceItem(_ source: SearchState.SourceApp?, title: String) -> NSMenuItem {
        /// Native menu checkmarks mirror the active source when the menu reopens.
        let item = NSMenuItem(title: title, action: #selector(MenuActionTarget.performAction(_:)), keyEquivalent: "")
        item.target = MenuActionTarget.shared
        item.representedObject = MenuAction.setSourceApp(source, appState)
        item.state = searchState.sourceApp == source ? .on : .off
        if case .bundle(let id) = source {
            item.image = AppIconProvider.icon(for: id)
            item.toolTip = id
        }
        return item
    }
}

// MARK: - Pinboard Tab Context Menu

/// Transparent AppKit overlay capturing secondary clicks on a pinboard tab so its menu
/// opens cleanly below the navigation bar instead of overlapping the tab at the cursor.
private struct PinboardTabContextMenuOverlay: NSViewRepresentable {
    /// Callback opening the pinboard editor popover.
    let onEdit: @MainActor () -> Void
    /// Callback opening the delete-pinboard confirmation alert.
    let onDelete: @MainActor () -> Void

    func makeNSView(context: Context) -> PinboardTabContextMenuView {
        /// Overlay NSView passing all non-context pointer events through to SwiftUI.
        let view = PinboardTabContextMenuView()
        view.onEdit = onEdit
        view.onDelete = onDelete
        return view
    }

    func updateNSView(_ nsView: PinboardTabContextMenuView, context: Context) {
        nsView.onEdit = onEdit
        nsView.onDelete = onDelete
    }
}

/// AppKit hit-test overlay that intercepts only right-clicks and Control-clicks to show an
/// anchored `NSMenu` directly below the tab's leading edge.
@MainActor
private final class PinboardTabContextMenuView: NSView {
    /// Handler invoked when "Edit Pinboard…" is chosen.
    var onEdit: (@MainActor () -> Void)?
    /// Handler invoked when "Delete Pinboard" is chosen.
    var onDelete: (@MainActor () -> Void)?

    /// Allow right-clicks to trigger immediately while Popback's panel is non-activating.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Captures only secondary clicks inside the tab bounds; leaves left clicks, drags,
    /// drops, hovers, and tooltips completely untouched for SwiftUI.
    /// - Parameter point: Pointer location in superview coordinates.
    /// - Returns: `self` for right-click / Control-click inside bounds, otherwise `nil`.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent ?? window?.currentEvent else { return nil }
        /// Whether the active AppKit event requests a context menu.
        let isContextClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        guard isContextClick else { return nil }
        return super.hitTest(point)
    }

    override func rightMouseDown(with event: NSEvent) {
        presentAnchoredMenu()
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            presentAnchoredMenu()
        } else {
            super.mouseDown(with: event)
        }
    }

    /// Builds and presents the tab's action menu anchored cleanly below the tab's bottom-leading edge.
    private func presentAnchoredMenu() {
        /// Native context menu listing Edit and Delete actions for the pinboard.
        let menu = NSMenu()

        /// Opens the compact popover to rename or recolor this pinboard.
        let editItem = NSMenuItem(
            title: String(localized: "Edit Pinboard…"),
            action: #selector(handleEdit),
            keyEquivalent: ""
        )
        editItem.target = self
        menu.addItem(editItem)

        menu.addItem(.separator())

        /// Prompts before deleting this pinboard while preserving clipboard history clips.
        let deleteItem = NSMenuItem(
            title: String(localized: "Delete Pinboard"),
            action: #selector(handleDelete),
            keyEquivalent: ""
        )
        deleteItem.target = self
        menu.addItem(deleteItem)

        // In unflipped AppKit view coordinates, `y = 0` is the tab's bottom edge, so `-contextMenuGap`
        // places the menu's top-left corner cleanly below the navigation bar.
        /// Anchor point below the tab's bottom-leading corner in local view coordinates.
        let anchorInView = NSPoint(x: 0, y: -DesignTokens.Nav.contextMenuGap)
        /// Anchor point translated into window coordinates.
        let anchorInWindow = convert(anchorInView, to: nil)
        /// Global screen coordinate aligning the menu's top-left corner cleanly below the tab.
        let screenPoint = window?.convertPoint(toScreen: anchorInWindow) ?? NSEvent.mouseLocation
        menu.popUp(positioning: nil, at: screenPoint, in: nil)
    }

    @objc private func handleEdit() {
        /// Captured edit handler run after `NSMenu` finishes dismissing.
        let action = onEdit
        Task { @MainActor in
            action?()
        }
    }

    @objc private func handleDelete() {
        /// Captured delete handler run after `NSMenu` finishes dismissing.
        let action = onDelete
        Task { @MainActor in
            action?()
        }
    }
}

// MARK: - NSMenu action helpers

private enum MenuAction {
    case toggleContentType(ContentType, SearchState)
    case clearFilters(SearchState)
    case setDateFilter(SearchState.DateFilter, SearchState)
    case setSourceApp(SearchState.SourceApp?, AppState)
    case toggleAlwaysPlainText
    case openSettings(AppState)
}

@MainActor
private final class MenuActionTarget: NSObject {
    static let shared = MenuActionTarget()

    @objc func performAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? MenuAction else { return }
        Task { @MainActor in
            switch action {
            case .toggleContentType(let type, let state):
                state.toggleContentType(type)
            case .clearFilters(let state):
                state.clearFilters()
            case .setDateFilter(let filter, let state):
                state.dateFilter = filter
            case .setSourceApp(let source, let appState):
                appState.panelController.selectTab(.history)
                if appState.searchState.sourceApp != source {
                    appState.searchState.selectedIndex = nil
                    appState.searchState.sourceApp = source
                }
            case .toggleAlwaysPlainText:
                let key = PasteService.alwaysPlainTextDefaultsKey
                UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
            case .openSettings(let appState):
                appState.openSettings()
            }
        }
    }
}

// MARK: - Pinboard tab drops

extension UTType {
    /// A pinboard tab dragged within the panel to reorder it (#3).
    static let popbackPinboardTab = UTType(exportedAs: AppIdentity.namespace + ".pinboard-tab")
}

struct TabDropIndicator: Equatable {
    let pinboardID: UUID
    let edge: HorizontalEdge
}

/// A pinboard tab takes two kinds of drops: another pinboard tab, which moves
/// there, and clips, which are added (or moved from another pinboard).
private struct PinboardTabDropDelegate: DropDelegate {
    let pinboardID: UUID
    @Binding var draggingPinboardID: UUID?
    @Binding var targetedPinboardID: UUID?
    @Binding var indicator: TabDropIndicator?
    let landingEdge: (UUID) -> HorizontalEdge?
    let moveTab: (UUID) -> Void
    let dropClips: ([NSItemProvider]) -> Bool

    private static let clipTypes: [UTType] = [.popbackClipboardItemID, .text, .url, .fileURL, .image, .data, .item]

    private func isTabDrag(_ info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.popbackPinboardTab])
    }

    func validateDrop(info: DropInfo) -> Bool {
        return isTabDrag(info) || info.hasItemsConforming(to: Self.clipTypes)
    }

    func dropEntered(info: DropInfo) {
        if isTabDrag(info) {
            indicator = landingEdge(pinboardID).map { TabDropIndicator(pinboardID: pinboardID, edge: $0) }
        } else {
            targetedPinboardID = pinboardID
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: isTabDrag(info) ? .move : .copy)
    }

    func dropExited(info: DropInfo) {
        if targetedPinboardID == pinboardID { targetedPinboardID = nil }
        if indicator?.pinboardID == pinboardID { indicator = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        if isTabDrag(info) {
            indicator = nil
            moveTab(pinboardID)
            draggingPinboardID = nil
            return true
        }
        targetedPinboardID = nil
        return dropClips(info.itemProviders(for: Self.clipTypes))
    }
}
