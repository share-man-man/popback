// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftData
import UniformTypeIdentifiers

/// Shared file-panel coordinator for exporting and importing Popback JSON backups.
@MainActor
enum BackupTransferPresenter {
    /// Default filename suggested when exporting a backup.
    private static let defaultBackupFilename = "popback-backup.json"

    /// Presents a save panel and writes a JSON backup of history, pinboards, and excluded apps.
    /// - Parameter modelContext: SwiftData context containing the user's library.
    /// - Returns: A localized completion or error message, or `nil` if the user canceled.
    static func exportBackup(modelContext: ModelContext) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        /// Save panel prompting for the backup destination.
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = defaultBackupFilename
        panel.title = String(localized: "Export Popback Backup")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            /// Serialized JSON payload of the current library.
            let data = try TransferService.exportDocument(context: modelContext)
            try data.write(to: url, options: .atomic)
            return String(localized: "Backup exported successfully.")
        } catch {
            return String(localized: "Export failed: \(error.localizedDescription)")
        }
    }

    /// Presents an open panel and merges a Popback JSON backup into the local library.
    /// - Parameters:
    ///   - modelContext: SwiftData context receiving imported records.
    ///   - clipboardMonitor: Monitor to refresh excluded apps and latest history items after import.
    /// - Returns: A localized completion or error message, or `nil` if the user canceled.
    static func importBackup(
        modelContext: ModelContext,
        clipboardMonitor: ClipboardMonitor
    ) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        /// Open panel prompting for an existing Popback backup file.
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = String(localized: "Import Popback Backup")
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            /// Raw bytes read from the chosen JSON backup.
            let data = try Data(contentsOf: url)
            /// Summary describing how many clips, pinboards, and exclusions were merged.
            let summary = try TransferService.importDocument(data, context: modelContext)
            clipboardMonitor.loadExcludedApps()
            clipboardMonitor.refreshLatestItems()
            return summary.localizedMessage
        } catch {
            return String(localized: "Import failed: \(error.localizedDescription)")
        }
    }
}
