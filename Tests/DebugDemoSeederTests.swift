// Modified for Popback on 2026-11-30. SPDX-License-Identifier: GPL-3.0-only
#if DEBUG
import AppKit
import SwiftData
import XCTest

final class DebugDemoSeederTests: XCTestCase {

    func testLaunchModeAndScreenshotFlagParsing() {
        XCTAssertNil(DebugDemoSeeder.launchMode(arguments: ["/Applications/PopbackDev.app"]))
        XCTAssertEqual(
            DebugDemoSeeder.launchMode(arguments: ["PopbackDev", DebugDemoSeeder.LaunchArgument.seedDemo]),
            .seed
        )
        XCTAssertEqual(
            DebugDemoSeeder.launchMode(arguments: ["PopbackDev", DebugDemoSeeder.LaunchArgument.resetDemo]),
            .resetAndSeed
        )
        // `--reset-demo` takes precedence when both flags are supplied.
        XCTAssertEqual(
            DebugDemoSeeder.launchMode(arguments: [
                "PopbackDev",
                DebugDemoSeeder.LaunchArgument.seedDemo,
                DebugDemoSeeder.LaunchArgument.resetDemo,
            ]),
            .resetAndSeed
        )

        XCTAssertNil(DebugDemoSeeder.screenshotOutputDirectory(arguments: ["PopbackDev"]))
        XCTAssertEqual(
            DebugDemoSeeder.screenshotOutputDirectory(arguments: [
                "PopbackDev",
                DebugDemoSeeder.LaunchArgument.renderScreenshots,
                "/tmp/popback-shots",
            ])?.path,
            "/tmp/popback-shots"
        )
    }

    func testDemoVideoOptionsFlagParsingAndRendererCurves() {
        XCTAssertNil(DebugDemoSeeder.demoVideoOptions(arguments: ["PopbackDev"]))
        // Reject missing or flag-prefixed directory arguments.
        XCTAssertNil(DebugDemoSeeder.demoVideoOptions(arguments: [
            "PopbackDev",
            DebugDemoSeeder.LaunchArgument.renderDemoVideo,
        ]))
        XCTAssertNil(DebugDemoSeeder.demoVideoOptions(arguments: [
            "PopbackDev",
            DebugDemoSeeder.LaunchArgument.renderDemoVideo,
            DebugDemoSeeder.LaunchArgument.noDemoCaptions,
        ]))

        /// Default English options with captions enabled.
        let defaultOptions = DebugDemoSeeder.demoVideoOptions(arguments: [
            "PopbackDev",
            DebugDemoSeeder.LaunchArgument.renderDemoVideo,
            "/tmp/popback-video",
        ])
        XCTAssertEqual(defaultOptions?.outputDirectory.path, "/tmp/popback-video")
        XCTAssertEqual(defaultOptions?.localeIdentifier, "en")
        XCTAssertEqual(defaultOptions?.showsCaptions, true)

        /// Separate `--demo-locale zh-CN` and `--no-captions` flags.
        let chineseOptions = DebugDemoSeeder.demoVideoOptions(arguments: [
            "PopbackDev",
            DebugDemoSeeder.LaunchArgument.renderDemoVideo,
            "/tmp/popback-video-zh",
            DebugDemoSeeder.LaunchArgument.demoLocale,
            "zh-CN",
            DebugDemoSeeder.LaunchArgument.noDemoCaptions,
        ])
        XCTAssertEqual(chineseOptions?.outputDirectory.path, "/tmp/popback-video-zh")
        XCTAssertEqual(chineseOptions?.localeIdentifier, "zh-Hans")
        XCTAssertEqual(chineseOptions?.showsCaptions, false)

        /// Inline `--demo-locale=zh-Hans` syntax.
        let inlineChineseOptions = DebugDemoSeeder.demoVideoOptions(arguments: [
            "PopbackDev",
            DebugDemoSeeder.LaunchArgument.renderDemoVideo,
            "/tmp/popback-video-inline",
            "\(DebugDemoSeeder.LaunchArgument.demoLocale)=zh-Hans",
        ])
        XCTAssertEqual(inlineChineseOptions?.localeIdentifier, "zh-Hans")
        XCTAssertEqual(inlineChineseOptions?.showsCaptions, true)

        // Verify timeline easing curves stay bounded and hit exact endpoints.
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.normalizedProgress(at: 1.0, from: 2.0, to: 4.0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.normalizedProgress(at: 3.0, from: 2.0, to: 4.0), 0.5, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.normalizedProgress(at: 5.0, from: 2.0, to: 4.0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.easeOutCubic(0.0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.easeOutCubic(1.0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.easeInOutQuart(0.0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.easeInOutQuart(0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.easeInOutQuart(1.0), 1.0, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.springPop(0.0), 0.0, accuracy: 1e-9)
        XCTAssertEqual(DebugDemoSeeder.VideoTimelineMath.springPop(1.0), 1.0, accuracy: 1e-9)
    }

    @MainActor
    func testSeedCoversAllSupportedContentTypesWithNeutralEnglishContentAndIsIdempotent() throws {
        /// Isolated in-memory container preventing any disk side effects.
        let container = try makeInMemoryContainer()
        /// Main context populated by the seeder.
        let context = container.mainContext
        /// Fixed reference time for deterministic `copiedAt` assertions.
        let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

        /// First seed populates all demo clips, pinboards, and entries.
        let first = try DebugDemoSeeder.seed(into: context, now: fixedNow)
        XCTAssertEqual(first.insertedItems, DebugDemoSeeder.DemoID.allClipIDs.count)
        XCTAssertEqual(first.skippedItems, 0)
        XCTAssertEqual(first.insertedBoards, DebugDemoSeeder.DemoID.allBoardIDs.count)
        XCTAssertEqual(
            first.insertedEntries,
            DebugDemoSeeder.DemoID.snippetsEntryIDs.count + DebugDemoSeeder.DemoID.designEntryIDs.count
        )

        /// All persisted clips after the initial seed.
        let items = try context.fetch(FetchDescriptor<ClipboardItem>())
        XCTAssertEqual(items.count, DebugDemoSeeder.DemoID.allClipIDs.count)

        /// Distinct content types represented across demo items.
        let seededTypes = Set(items.map(\.contentType))
        /// Every usable content type other than `.unknown` must be covered.
        let expectedTypes: Set<ContentType> = [.plainText, .richText, .html, .image, .url, .fileURL, .color]
        XCTAssertTrue(expectedTypes.isSubset(of: seededTypes))

        // Verify demo copy stays in English with no personal identifiers.
        /// Combined searchable text across every demo clip and pinboard.
        let boards = try context.fetch(FetchDescriptor<Pinboard>())
        /// Demo pinboards should carry curated preset dot colors out of the box.
        let snippetsBoard = try XCTUnwrap(boards.first { $0.id == DebugDemoSeeder.DemoID.snippetsBoard })
        let designBoard = try XCTUnwrap(boards.first { $0.id == DebugDemoSeeder.DemoID.designBoard })
        XCTAssertEqual(snippetsBoard.color, .terracotta)
        XCTAssertEqual(designBoard.color, .teal)
        let allStrings: [String] = items.flatMap { [$0.textContent, $0.userTitle, $0.sourceAppName].compactMap { $0 } }
            + boards.map(\.name)
        for text in allStrings {
            XCTAssertFalse(
                text.localizedCaseInsensitiveContains("share-man-man"),
                "Demo fixtures must not contain personal handles: \(text)"
            )
            XCTAssertFalse(
                text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) },
                "Demo fixtures must stay in English: \(text)"
            )
        }

        // Verify generated PNG image and thumbnail decode cleanly.
        let imageClip = try XCTUnwrap(items.first { $0.id == DebugDemoSeeder.DemoID.brandCardImage })
        XCTAssertNotNil(NSImage(data: imageClip.rawData))
        let thumbData = try XCTUnwrap(imageClip.thumbnailData)
        XCTAssertNotNil(NSImage(data: thumbData))

        // Verify RTF payload parses back into an attributed string.
        let rtfClip = try XCTUnwrap(items.first { $0.id == DebugDemoSeeder.DemoID.richTextRelease })
        XCTAssertNotNil(NSAttributedString(rtf: rtfClip.rawData, documentAttributes: nil))
        XCTAssertTrue(PasteService.supportsPlainText(rtfClip))

        // Verify both single-file and multi-file Finder payloads parse with `FileClip`.
        let singleFileClip = try XCTUnwrap(items.first { $0.id == DebugDemoSeeder.DemoID.singleFile })
        let singleFiles = try XCTUnwrap(FileClip(data: singleFileClip.rawData))
        XCTAssertEqual(singleFiles.urls.count, 1)

        let groupFileClip = try XCTUnwrap(items.first { $0.id == DebugDemoSeeder.DemoID.fileGroup })
        let groupFiles = try XCTUnwrap(FileClip(data: groupFileClip.rawData))
        XCTAssertGreaterThan(groupFiles.urls.count, 1)

        // Verify a second seed is completely idempotent.
        let second = try DebugDemoSeeder.seed(into: context, now: fixedNow)
        XCTAssertEqual(second.insertedItems, 0)
        XCTAssertEqual(second.skippedItems, DebugDemoSeeder.DemoID.allClipIDs.count)
        XCTAssertEqual(second.insertedBoards, 0)
        XCTAssertEqual(second.insertedEntries, 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ClipboardItem>()), DebugDemoSeeder.DemoID.allClipIDs.count)
    }

    @MainActor
    func testResetAndSeedReplacesExistingClipsAndPinboards() throws {
        /// Isolated in-memory container with pre-existing dev history.
        let container = try makeInMemoryContainer()
        let context = container.mainContext

        /// User-created clip that should be wiped by `resetAndSeed`.
        let existingClip = ClipboardItem(
            contentType: .plainText,
            rawData: Data("Old scratch clip".utf8),
            textContent: "Old scratch clip",
            contentHash: "old-hash"
        )
        /// User-created pinboard that should be wiped by `resetAndSeed`.
        let existingBoard = Pinboard(name: "Old Board", displayOrder: 0)
        context.insert(existingClip)
        context.insert(existingBoard)
        try context.save()

        /// Reset and re-seed leaves only fresh demo data.
        let result = try DebugDemoSeeder.resetAndSeed(into: context)
        XCTAssertEqual(result.insertedItems, DebugDemoSeeder.DemoID.allClipIDs.count)
        XCTAssertEqual(result.insertedBoards, DebugDemoSeeder.DemoID.allBoardIDs.count)

        let remainingItems = try context.fetch(FetchDescriptor<ClipboardItem>())
        XCTAssertEqual(Set(remainingItems.map(\.id)), DebugDemoSeeder.DemoID.allClipIDs)
        let remainingBoards = try context.fetch(FetchDescriptor<Pinboard>())
        XCTAssertEqual(Set(remainingBoards.map(\.id)), DebugDemoSeeder.DemoID.allBoardIDs)
    }

    @MainActor
    func testRemoveDemoDataPreservesUserClipsAndPinboards() throws {
        /// Isolated in-memory container combining user records and seeded demo records.
        let container = try makeInMemoryContainer()
        let context = container.mainContext

        /// User clip that lives on a user pinboard and must remain pinned.
        let userPinnedClip = ClipboardItem(
            contentType: .plainText,
            rawData: Data("Keep me pinned".utf8),
            textContent: "Keep me pinned",
            contentHash: "user-pinned-hash"
        )
        userPinnedClip.isPinned = true

        /// User clip later added to a demo pinboard; its pin flag should clear when the demo board disappears.
        let userOnDemoBoardClip = ClipboardItem(
            contentType: .plainText,
            rawData: Data("User clip on demo board".utf8),
            textContent: "User clip on demo board",
            contentHash: "user-demo-board-hash"
        )
        userOnDemoBoardClip.isPinned = true

        /// User-owned pinboard that must survive demo removal.
        let userBoard = Pinboard(name: "Personal", displayOrder: 0)
        /// Membership keeping `userPinnedClip` on `userBoard`.
        let userEntry = PinboardEntry(clipboardItem: userPinnedClip, pinboard: userBoard, displayOrder: 0)

        context.insert(userPinnedClip)
        context.insert(userOnDemoBoardClip)
        context.insert(userBoard)
        context.insert(userEntry)
        try context.save()

        // Seed demo data alongside user data and attach a user clip to a demo board.
        try DebugDemoSeeder.seed(into: context)
        let demoBoard = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Pinboard>())
                .first { $0.id == DebugDemoSeeder.DemoID.snippetsBoard }
        )
        /// Cross-link attaching a user clip to a demo board.
        let crossEntry = PinboardEntry(clipboardItem: userOnDemoBoardClip, pinboard: demoBoard, displayOrder: 99)
        context.insert(crossEntry)
        try context.save()

        /// Remove only demo-owned records.
        let removed = try DebugDemoSeeder.removeDemoData(from: context)
        XCTAssertEqual(removed.removedItems, DebugDemoSeeder.DemoID.allClipIDs.count)
        XCTAssertEqual(removed.removedBoards, DebugDemoSeeder.DemoID.allBoardIDs.count)
        XCTAssertGreaterThan(removed.removedEntries, 0)

        /// Only the two user clips should remain.
        let remainingItems = try context.fetch(FetchDescriptor<ClipboardItem>())
        XCTAssertEqual(Set(remainingItems.map(\.id)), [userPinnedClip.id, userOnDemoBoardClip.id])
        XCTAssertTrue(userPinnedClip.isPinned)
        XCTAssertFalse(userOnDemoBoardClip.isPinned)

        /// Only the user pinboard should remain.
        let remainingBoards = try context.fetch(FetchDescriptor<Pinboard>())
        XCTAssertEqual(remainingBoards.map(\.id), [userBoard.id])
    }

    // MARK: - Helpers

    /// Creates an isolated in-memory SwiftData container matching Popback's schema.
    private func makeInMemoryContainer() throws -> ModelContainer {
        /// Schema containing every persisted model used by `DebugDemoSeeder`.
        let schema = Schema([
            ClipboardItem.self,
            Pinboard.self,
            PinboardEntry.self,
            ExcludedApp.self,
        ])
        /// In-memory configuration so tests never touch local application support files.
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }
}
#endif
