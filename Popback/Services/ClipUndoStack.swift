import Foundation
import SwiftData

/// Deletes clips and pinboard entries in a way ⌘Z can put back (#45).
///
/// Each deletion keeps a value snapshot, so undoing recreates the clip with
/// its original id and copy date (which puts it back in its place in the
/// history) and its pinboard entries in their original positions.
@MainActor
final class ClipUndoStack {
    private struct ClipSnapshot {
        let id: UUID
        let contentTypeRaw: String
        let rawData: Data
        let textContent: String?
        let thumbnailData: Data?
        let sourceAppName: String?
        let sourceAppBundleId: String?
        let contentHash: String
        let copiedAt: Date
        let userTitle: String?
        let isPinned: Bool
        let rawByteCount: Int64?
        let imagePixelWidth: Int?
        let imagePixelHeight: Int?
        let imageFormatName: String?
    }

    private struct EntrySnapshot {
        let id: UUID
        let clipID: UUID
        let pinboardID: UUID
        let displayOrder: Int
        let addedAt: Date
    }

    private enum Record {
        case clip(ClipSnapshot, entries: [EntrySnapshot])
        case entry(EntrySnapshot)
        /// `added` is the entry created in the destination, nil when the clip
        /// was already there.
        case move(EntrySnapshot, added: UUID?, destinationID: UUID)
        case edit(clipID: UUID, text: String?, rawData: Data, contentHash: String)
    }

    private static let limit = 20
    private var records: [Record] = []

    var canUndo: Bool { !records.isEmpty }

    /// Discards all pending undo snapshots (used after bulk resets so deleted data cannot be restored).
    func clear() {
        records.removeAll()
    }

    /// Deletes the clip from history together with its pinboard entries.
    /// - Parameters:
    ///   - item: Active `ClipboardItem` attached to `context`.
    ///   - context: SwiftData context owning `item`.
    /// - Returns: `true` if `item` was live and deleted; `false` if it was already detached or deleted.
    @discardableResult
    func deleteClip(_ item: ClipboardItem, in context: ModelContext) -> Bool {
        // Guard against rapid repeated deletes hitting a stale UI reference before `@Query` updates.
        guard !item.isDeleted, item.modelContext != nil else { return false }
        /// Identifier of the clip being deleted.
        let itemID = item.id
        /// Fetch descriptor for pinboard links pointing at this clip.
        let descriptor = FetchDescriptor<PinboardEntry>(
            predicate: #Predicate { $0.clipboardItem?.id == itemID }
        )
        /// Existing pinboard entries removed alongside the clip.
        let entries = (try? context.fetch(descriptor)) ?? []
        /// Value snapshots of those entries so undo can restore them in place.
        let entrySnapshots = entries.compactMap(Self.snapshot(of:))
        push(.clip(Self.snapshot(of: item), entries: entrySnapshots))

        /// Pinboard identifiers whose display orders need renumbering after removal.
        let pinboards = Set(entries.compactMap { $0.pinboard?.id })
        entries.forEach(context.delete)
        context.delete(item)
        try? context.save()
        pinboards.forEach { renumber(pinboardID: $0, in: context) }
        return true
    }

    /// Removes the clip from one pinboard only; the clip stays in history.
    /// - Parameters:
    ///   - entry: Active `PinboardEntry` attached to `context`.
    ///   - context: SwiftData context owning `entry`.
    /// - Returns: `true` if `entry` was live and removed; `false` if already detached or deleted.
    @discardableResult
    func removeEntry(_ entry: PinboardEntry, in context: ModelContext) -> Bool {
        guard !entry.isDeleted, entry.modelContext != nil,
              let snapshot = Self.snapshot(of: entry) else { return false }
        push(.entry(snapshot))
        context.delete(entry)
        try? context.save()
        renumber(pinboardID: snapshot.pinboardID, in: context)
        return true
    }

    /// Moves a clip from its pinboard to another one. When the destination
    /// already has the clip, this only removes it from the source.
    func moveEntry(_ entry: PinboardEntry, to destination: Pinboard, in context: ModelContext) {
        guard let snapshot = Self.snapshot(of: entry), let item = entry.clipboardItem,
              snapshot.pinboardID != destination.id else { return }
        var addedID: UUID?
        let alreadyThere = destination.entries.contains { !$0.isDeleted && $0.clipboardItem?.id == snapshot.clipID }
        if !alreadyThere {
            let nextOrder = (destination.entries.filter { !$0.isDeleted }.map(\.displayOrder).max() ?? -1) + 1
            let added = PinboardEntry(clipboardItem: item, pinboard: destination, displayOrder: nextOrder)
            context.insert(added)
            addedID = added.id
        }
        push(.move(snapshot, added: addedID, destinationID: destination.id))
        context.delete(entry)
        try? context.save()
        renumber(pinboardID: snapshot.pinboardID, in: context)
    }

    /// Replaces a plain text clip's content (#54). The clip keeps its id,
    /// copy date and pinboard places, so the edit shows everywhere it is.
    func editText(of item: ClipboardItem, to text: String, in context: ModelContext) {
        push(.edit(clipID: item.id, text: item.textContent, rawData: item.rawData, contentHash: item.contentHash))
        let data = Data(text.utf8)
        item.textContent = text
        item.rawData = data
        item.contentHash = ClipFingerprint.compute(
            contentType: item.contentType,
            rawData: data,
            textContent: text
        )
        try? context.save()
    }

    /// Restores the most recent deletion. Returns false when there is nothing
    /// to restore or it can no longer be restored.
    @discardableResult
    func undo(in context: ModelContext) -> Bool {
        guard let record = records.popLast() else { return false }
        switch record {
        case .clip(let clip, let entries):
            let item = ClipboardItem(
                contentType: ContentType(rawValue: clip.contentTypeRaw) ?? .unknown,
                rawData: clip.rawData,
                textContent: clip.textContent,
                thumbnailData: clip.thumbnailData,
                sourceAppName: clip.sourceAppName,
                sourceAppBundleId: clip.sourceAppBundleId,
                contentHash: clip.contentHash
            )
            item.id = clip.id
            item.copiedAt = clip.copiedAt
            item.userTitle = clip.userTitle
            item.isPinned = clip.isPinned
            item.rawByteCount = clip.rawByteCount
            item.imagePixelWidth = clip.imagePixelWidth
            item.imagePixelHeight = clip.imagePixelHeight
            item.imageFormatName = clip.imageFormatName
            context.insert(item)
            for entry in entries {
                restore(entry, item: item, in: context)
            }
            try? context.save()
            return true

        case .move(let entry, let addedID, let destinationID):
            if let addedID {
                var descriptor = FetchDescriptor<PinboardEntry>(predicate: #Predicate { $0.id == addedID })
                descriptor.fetchLimit = 1
                if let added = try? context.fetch(descriptor).first {
                    context.delete(added)
                }
            }
            let clipID = entry.clipID
            var descriptor = FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.id == clipID })
            descriptor.fetchLimit = 1
            guard let item = try? context.fetch(descriptor).first else { return false }
            let restored = restore(entry, item: item, in: context)
            try? context.save()
            renumber(pinboardID: destinationID, in: context)
            return restored

        case .edit(let clipID, let text, let rawData, let contentHash):
            var descriptor = FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.id == clipID })
            descriptor.fetchLimit = 1
            guard let item = try? context.fetch(descriptor).first else { return false }
            item.textContent = text
            item.rawData = rawData
            item.contentHash = contentHash
            try? context.save()
            return true

        case .entry(let entry):
            let clipID = entry.clipID
            var descriptor = FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.id == clipID })
            descriptor.fetchLimit = 1
            guard let item = try? context.fetch(descriptor).first else { return false }
            let restored = restore(entry, item: item, in: context)
            try? context.save()
            return restored
        }
    }

    // MARK: - Helpers

    private func push(_ record: Record) {
        records.append(record)
        if records.count > Self.limit {
            records.removeFirst(records.count - Self.limit)
        }
    }

    /// Puts an entry back at its old position, moving later entries down.
    @discardableResult
    private func restore(_ snapshot: EntrySnapshot, item: ClipboardItem, in context: ModelContext) -> Bool {
        let pinboardID = snapshot.pinboardID
        var descriptor = FetchDescriptor<Pinboard>(predicate: #Predicate { $0.id == pinboardID })
        descriptor.fetchLimit = 1
        guard let pinboard = try? context.fetch(descriptor).first else { return false }
        for other in pinboard.entries where other.displayOrder >= snapshot.displayOrder {
            other.displayOrder += 1
        }
        let entry = PinboardEntry(clipboardItem: item, pinboard: pinboard, displayOrder: snapshot.displayOrder)
        entry.id = snapshot.id
        entry.addedAt = snapshot.addedAt
        context.insert(entry)
        return true
    }

    /// Keeps a pinboard's order contiguous after a removal.
    private func renumber(pinboardID: UUID, in context: ModelContext) {
        var descriptor = FetchDescriptor<Pinboard>(predicate: #Predicate { $0.id == pinboardID })
        descriptor.fetchLimit = 1
        guard let pinboard = try? context.fetch(descriptor).first else { return }
        let ordered = pinboard.entries
            .filter { !$0.isDeleted }
            .sorted { $0.displayOrder < $1.displayOrder }
        for (index, entry) in ordered.enumerated() where entry.displayOrder != index {
            entry.displayOrder = index
        }
        try? context.save()
    }

    private static func snapshot(of item: ClipboardItem) -> ClipSnapshot {
        ClipSnapshot(
            id: item.id,
            contentTypeRaw: item.contentTypeRaw,
            rawData: item.rawData,
            textContent: item.textContent,
            thumbnailData: item.thumbnailData,
            sourceAppName: item.sourceAppName,
            sourceAppBundleId: item.sourceAppBundleId,
            contentHash: item.contentHash,
            copiedAt: item.copiedAt,
            userTitle: item.userTitle,
            isPinned: item.isPinned,
            rawByteCount: item.rawByteCount,
            imagePixelWidth: item.imagePixelWidth,
            imagePixelHeight: item.imagePixelHeight,
            imageFormatName: item.imageFormatName
        )
    }

    private static func snapshot(of entry: PinboardEntry) -> EntrySnapshot? {
        guard let clipID = entry.clipboardItem?.id, let pinboardID = entry.pinboard?.id else { return nil }
        return EntrySnapshot(
            id: entry.id,
            clipID: clipID,
            pinboardID: pinboardID,
            displayOrder: entry.displayOrder,
            addedAt: entry.addedAt
        )
    }
}
