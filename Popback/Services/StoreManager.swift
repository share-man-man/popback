// Modified for Popback on 2026-11-27. SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os.log

enum StoreManager {

    static let logger = Logger(popbackCategory: "StoreManager")

    /// Directory SwiftData uses for externally stored clipboard payloads.
    private static let newSupportDirName = ".Popback_SUPPORT"

    /// Returns the library inside Popback's own Application Support directory.
    /// - Parameter applicationSupport: Root directory, overridable for isolated tests.
    static func resolveStoreURL(in applicationSupport: URL = URL.applicationSupportDirectory) -> URL {
        /// Each installation uses the namespace registered by this application.
        let directory = applicationSupport.appending(component: AppIdentity.namespace, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(component: "Popback.store")
    }

    /// Creates or refreshes the backup of SQLite files and external storage blobs incrementally.
    /// External blob files are immutable UUID payloads, so existing blobs of matching size are skipped
    /// instead of deleting and re-copying the entire support directory on every launch.
    /// - Parameter storeURL: Primary `Popback.store` file URL.
    static func backupStore(at storeURL: URL) {
        /// File manager performing directory inspection and APFS copy-on-write clones.
        let fm = FileManager.default
        /// Parent Application Support directory holding the store and support folder.
        let dir = storeURL.deletingLastPathComponent()
        /// Base filename (`Popback.store`).
        let name = storeURL.lastPathComponent

        guard fm.fileExists(atPath: storeURL.path) else { return }

        for suffix in ["", "-wal", "-shm"] {
            /// Source SQLite or WAL/SHM journal file.
            let src = dir.appendingPathComponent(name + suffix)
            /// Corresponding `.backup` file path.
            let dst = dir.appendingPathComponent(name + ".backup" + suffix)
            // Always clear stale backup journals first so an outdated `.backup-wal` is never replayed.
            try? fm.removeItem(at: dst)
            guard fm.fileExists(atPath: src.path) else { continue }
            try? fm.copyItem(at: src, to: dst)
        }

        /// SwiftData external-storage directory containing large image/RTF blobs.
        let srcSupport = dir.appendingPathComponent(newSupportDirName)
        /// Backup mirror of the external-storage directory.
        let dstSupport = dir.appendingPathComponent(newSupportDirName + ".backup")
        syncDirectoryIncrementally(from: srcSupport, to: dstSupport, fileManager: fm)

        logger.info("Backup synchronized")
    }

    /// Incrementally mirrors `sourceDir` into `backupDir`, copying only new or resized files
    /// and pruning removed files so large external image stores sync in milliseconds.
    /// - Parameters:
    ///   - sourceDir: Live directory to mirror.
    ///   - backupDir: Destination backup directory.
    ///   - fileManager: FileManager instance executing filesystem operations.
    private static func syncDirectoryIncrementally(
        from sourceDir: URL,
        to backupDir: URL,
        fileManager: FileManager
    ) {
        var isSourceDir: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceDir.path, isDirectory: &isSourceDir),
              isSourceDir.boolValue else {
            try? fileManager.removeItem(at: backupDir)
            return
        }

        try? fileManager.createDirectory(at: backupDir, withIntermediateDirectories: true)

        /// Current entry names in the live directory.
        let sourceNames = Set((try? fileManager.contentsOfDirectory(atPath: sourceDir.path)) ?? [])
        /// Existing entry names in the backup directory.
        let backupNames = Set((try? fileManager.contentsOfDirectory(atPath: backupDir.path)) ?? [])

        // Remove stale blobs that were pruned from the live store.
        for obsoleteName in backupNames.subtracting(sourceNames) {
            try? fileManager.removeItem(at: backupDir.appendingPathComponent(obsoleteName))
        }

        for entryName in sourceNames {
            /// Source child URL.
            let srcEntry = sourceDir.appendingPathComponent(entryName)
            /// Destination child URL.
            let dstEntry = backupDir.appendingPathComponent(entryName)
            var isChildDir: ObjCBool = false
            guard fileManager.fileExists(atPath: srcEntry.path, isDirectory: &isChildDir) else { continue }

            if isChildDir.boolValue {
                syncDirectoryIncrementally(from: srcEntry, to: dstEntry, fileManager: fileManager)
                continue
            }

            if let srcSize = (try? fileManager.attributesOfItem(atPath: srcEntry.path))?[.size] as? NSNumber,
               let dstSize = (try? fileManager.attributesOfItem(atPath: dstEntry.path))?[.size] as? NSNumber,
               srcSize == dstSize {
                continue
            }

            try? fileManager.removeItem(at: dstEntry)
            try? fileManager.copyItem(at: srcEntry, to: dstEntry)
        }
    }

    /// 손상 복구용: store 및 관련 파일을 지우지 않고 옆으로 옮긴다.
    /// 삭제하면 다음 실행의 backupStore()가 빈 store로 백업을 덮어써서 기록이 영구히 사라진다.
    /// 설정 오류처럼 파일이 멀쩡한데 열기만 실패한 경우에도 복구할 수 있게 남겨 둔다.
    static func quarantineStore(at storeURL: URL) {
        let fm = FileManager.default
        let dir = storeURL.deletingLastPathComponent()
        let name = storeURL.lastPathComponent
        let stamp = Int(Date().timeIntervalSince1970)
        let quarantine = dir.appendingPathComponent("Quarantine-\(stamp)", isDirectory: true)
        try? fm.createDirectory(at: quarantine, withIntermediateDirectories: true)

        for suffix in ["", "-wal", "-shm", ".backup", ".backup-wal", ".backup-shm"] {
            let src = dir.appendingPathComponent(name + suffix)
            guard fm.fileExists(atPath: src.path) else { continue }
            if suffix.hasPrefix(".backup") {
                try? fm.copyItem(at: src, to: quarantine.appendingPathComponent(name + suffix))
            } else {
                try? fm.moveItem(at: src, to: quarantine.appendingPathComponent(name + suffix))
            }
        }
        let support = dir.appendingPathComponent(newSupportDirName)
        if fm.fileExists(atPath: support.path) {
            try? fm.moveItem(at: support, to: quarantine.appendingPathComponent(newSupportDirName))
        }
        logger.error("Moved unreadable store to \(quarantine.path)")
    }
}
