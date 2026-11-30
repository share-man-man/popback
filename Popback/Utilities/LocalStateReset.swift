// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftData

/// Individual categories that the user can choose to reset from Settings > About > Maintenance.
enum ResetOption: String, CaseIterable, Identifiable, Sendable {
    /// Dismissed Accessibility notices, first-run welcome tour state, and skipped update metadata.
    case promptsAndTips
    /// Saved Clip Queue window position/size, temporary paste images, and in-memory caches.
    case windowAndCache
    /// Appearance, general, pasting, privacy switches, card header colors, and shortcuts.
    case preferences
    /// Saved list of apps excluded from clipboard capture.
    case excludedApps
    /// Clipboard history items (keeps pinboard clips unless `.pinboards` is also chosen).
    case clipboardHistory
    /// All pinboards and their entries (clears pinned clips too when combined with `.clipboardHistory`).
    case pinboards

    /// Stable identifier for SwiftUI lists and toggles.
    var id: String { rawValue }

    /// Whether resetting this category affects user preferences or sensitive stored data.
    var isSensitive: Bool {
        switch self {
        case .promptsAndTips, .windowAndCache:
            return false
        case .preferences, .excludedApps, .clipboardHistory, .pinboards:
            return true
        }
    }

    /// Low-risk maintenance items pre-selected when the Reset sheet opens.
    nonisolated static let standardOptions: [ResetOption] = [
        .promptsAndTips,
        .windowAndCache,
    ]

    /// Sensitive preferences and user data left unchecked by default so the user opts in explicitly.
    nonisolated static let sensitiveOptions: [ResetOption] = [
        .preferences,
        .excludedApps,
        .clipboardHistory,
        .pinboards,
    ]

    /// Default selection pre-checked in the Maintenance reset dialog.
    nonisolated static let defaultSelection: Set<ResetOption> = Set(standardOptions)

    /// Returns whether the chosen set includes any preference or user-data category.
    /// - Parameter options: Categories currently checked by the user.
    nonisolated static func containsSensitive(_ options: Set<ResetOption>) -> Bool {
        options.contains { $0.isSensitive }
    }
}

/// Coordinates selective resetting of prompts, caches, preferences, and SwiftData records.
enum LocalStateReset {
    /// UserDefaults key tracking whether the first-run welcome tour finished.
    nonisolated static let onboardingCompletedKey = "hasCompletedOnboarding"

    /// UserDefaults keys cleared by `.promptsAndTips`.
    nonisolated static let promptDefaultsKeys: [String] = [
        onboardingCompletedKey,
        AppUpdateDefaults.lastCheckDateKey,
        AppUpdateDefaults.skippedVersionKey,
        AccessibilityRecoveryDefaults.pendingUpdateFromFingerprintKey,
    ]

    /// UserDefaults keys cleared by `.windowAndCache`.
    nonisolated static let windowDefaultsKeys: [String] = [
        ClipQueuePlacement.defaultsKey,
        ClipQueueWindowSize.defaultsKey,
    ]

    /// Combined legacy list of non-preference local state keys.
    nonisolated static let userDefaultsKeys: [String] = promptDefaultsKeys + windowDefaultsKeys

    /// UserDefaults keys cleared by `.preferences`.
    nonisolated static let preferenceDefaultsKeys: [String] = [
        "appTheme",
        "animatesPanel",
        "panelWidthPercent",
        "panelHeight",
        "panelScreen",
        "panelTransparency",
        "cardHeaderColors",
        "playsSounds",
        "showMenuBarIcon",
        "historyLimit",
        HistoryRetention.defaultsKey,
        PasteService.alwaysPlainTextDefaultsKey,
        DirectPaste.enabledDefaultsKey,
        SelectionCopy.enabledDefaultsKey,
        ContentTypeClassifier.ignoresConfidentialDefaultsKey,
        ContentTypeClassifier.ignoresTransientDefaultsKey,
        AppUpdateDefaults.autoCheckKey,
        "quickLookKeyCode",
    ]

    /// Resets selected prompt flags, UserDefaults keys, and temporary files.
    /// - Parameters:
    ///   - options: Categories selected by the user; defaults to `ResetOption.defaultSelection`.
    ///   - guide: Live Direct Paste guidance state to reset when `.promptsAndTips` or `.preferences` is selected.
    ///   - defaults: UserDefaults store to update.
    ///   - tempDirectory: Optional temporary image directory cleared when `.windowAndCache` is selected.
    static func reset(
        options: Set<ResetOption> = ResetOption.defaultSelection,
        guide: inout DirectPastePermissionGuide,
        defaults: UserDefaults = .standard,
        tempDirectory: URL? = nil
    ) {
        if options.contains(.promptsAndTips) {
            guide.reset()
            for key in promptDefaultsKeys {
                defaults.removeObject(forKey: key)
            }
        }

        if options.contains(.windowAndCache) {
            for key in windowDefaultsKeys {
                defaults.removeObject(forKey: key)
            }
            if let tempDirectory {
                removeTempFiles(in: tempDirectory)
            }
        }

        if options.contains(.preferences) {
            guide.reset()
            for key in preferenceDefaultsKeys {
                defaults.removeObject(forKey: key)
            }
        }
    }

    /// Removes selected SwiftData entities inside a single rollback-safe save transaction.
    /// - Parameters:
    ///   - options: Categories selected by the user.
    ///   - context: SwiftData `ModelContext` owning history, pinboards, and excluded apps.
    @MainActor
    static func resetDatabase(options: Set<ResetOption>, in context: ModelContext) throws {
        /// Whether any database-backed category was requested.
        let needsDatabaseWork = options.contains(.excludedApps)
            || options.contains(.clipboardHistory)
            || options.contains(.pinboards)
        guard needsDatabaseWork else { return }

        // Commit any unrelated pending edits first so rollback only reverts this reset.
        if context.hasChanges {
            try context.save()
        }

        do {
            if options.contains(.excludedApps) {
                /// All excluded-app privacy rules to remove.
                let excludedApps = try context.fetch(FetchDescriptor<ExcludedApp>())
                for app in excludedApps {
                    context.delete(app)
                }
            }

            /// Whether all clipboard history items should be cleared.
            let clearsHistory = options.contains(.clipboardHistory)
            /// Whether all pinboards should be removed.
            let clearsPinboards = options.contains(.pinboards)

            if clearsHistory && clearsPinboards {
                /// Remove entries, pinboards, and every clip when both are selected.
                let entries = try context.fetch(FetchDescriptor<PinboardEntry>())
                for entry in entries { context.delete(entry) }
                let pinboards = try context.fetch(FetchDescriptor<Pinboard>())
                for pinboard in pinboards { context.delete(pinboard) }
                let clips = try context.fetch(FetchDescriptor<ClipboardItem>())
                for clip in clips { context.delete(clip) }
            } else if clearsHistory {
                /// Keep clips that still belong to any pinboard.
                let clearable = try HistoryRetention.clearableItems(in: context)
                for clip in clearable {
                    context.delete(clip)
                }
            } else if clearsPinboards {
                /// Remove boards and memberships while keeping clips in clipboard history.
                let entries = try context.fetch(FetchDescriptor<PinboardEntry>())
                for entry in entries { context.delete(entry) }
                let pinboards = try context.fetch(FetchDescriptor<Pinboard>())
                for pinboard in pinboards { context.delete(pinboard) }
                let pinnedClips = try context.fetch(
                    FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.isPinned })
                )
                for clip in pinnedClips {
                    clip.isPinned = false
                }
            }

            if context.hasChanges {
                try context.save()
            }
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Removes temporary files generated for image pastes and drags.
    /// - Parameter directory: Directory holding transient image files.
    static func removeTempFiles(in directory: URL) {
        /// Shared file manager used to enumerate and delete temporary items.
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }
        for url in contents {
            try? fm.removeItem(at: url)
        }
    }
}
