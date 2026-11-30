import AppKit
import CoreGraphics
import SwiftUI

/// Dedicated master-detail previewer for multi-file Finder selections ("File Group" / "文件组"),
/// letting users switch between member files via click, toolbar stepper, or `↑` / `↓` keys
/// and preview each file individually.
@MainActor
struct FileGroupClipPreviewer: ClipPreviewer {
    /// Canonical previewer identifier.
    let id: ClipPreviewerID = .fileGroup

    /// Matches `.fileURL` clips containing two or more file URLs.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        guard item.contentType == .fileURL, let files = FileClip(data: item.rawData) else {
            return false
        }
        return files.urls.count > 1
    }

    /// Uses the localized "Files" ("文件组") label matching `ClipboardCardView`.
    /// - Parameter item: File group clipboard item.
    func typeTitle(for item: ClipboardItem) -> String {
        String(localized: "Files")
    }

    /// Uses the stacked-documents SF Symbol matching `ClipboardCardView`.
    /// - Parameter item: File group clipboard item.
    func typeSystemImage(for item: ClipboardItem) -> String {
        "doc.on.doc"
    }

    /// Reserves comfortable split-pane dimensions for the file list sidebar and rich detail viewer.
    /// - Parameters:
    ///   - item: File group clipboard item.
    ///   - session: Active Quick Look session.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        /// Split-pane dimensions clamped to available screen space.
        let target = DesignTokens.QuickLook.fileGroupPreferredSize
        return CGSize(
            width: min(target.width, maxSize.width),
            height: min(target.height, maxSize.height)
        )
    }

    /// Summarizes the active file index, total file count, filename, and active file metadata in the footer.
    /// - Parameters:
    ///   - item: File group clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        /// Selection state tracking which member file is previewed.
        let selection = session.fileGroupSelection
        guard let url = selection.selectedURL else {
            return String(localized: "\(selection.urls.count) files")
        }
        /// Position indicator such as "File 1 of 3".
        let position = String(localized: "File \(selection.selectedIndex + 1) of \(selection.urls.count)")
        if let summary = session.activeFileSummary {
            return "\(position) · \(url.lastPathComponent) · \(summary)"
        }
        return "\(position) · \(url.lastPathComponent)"
    }

    /// Adds a previous/next file switcher stepper (and conditional image zoom controls) to the toolbar.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView? {
        AnyView(FileGroupToolbarAccessory(session: context.session))
    }

    /// Builds the split-pane file group switcher and per-file rich preview body.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        AnyView(
            FileGroupPreviewBody(
                session: context.session,
                onDismiss: context.onClose
            )
        )
    }
}

/// Toolbar controls for File Group previews: conditional image zoom plus `< 1 / N >` file stepper.
private struct FileGroupToolbarAccessory: View {
    /// Active Quick Look session holding `fileGroupSelection` and `zoom`.
    let session: QuickLookSession

    var body: some View {
        /// Current file-group selection state.
        let selection = session.fileGroupSelection

        HStack(spacing: 6) {
            if session.supportsZoom {
                PreviewZoomToolbarControls(zoom: session.zoom)
            }

            HStack(spacing: 0) {
                stepperButton(
                    systemImage: "chevron.up",
                    help: "Previous File (↑)",
                    enabled: selection.canSelectPrevious
                ) {
                    session.selectPreviousFile()
                }

                Text(verbatim: "\(selection.selectedIndex + 1) / \(selection.urls.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 42)
                    .frame(height: 26)

                stepperButton(
                    systemImage: "chevron.down",
                    help: "Next File (↓)",
                    enabled: selection.canSelectNext
                ) {
                    session.selectNextFile()
                }
            }
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    /// Renders one previous/next chevron button inside the file stepper control.
    /// - Parameters:
    ///   - systemImage: SF Symbol chevron direction.
    ///   - help: Localized tooltip with keyboard hint.
    ///   - enabled: Whether stepping in this direction is allowed.
    ///   - action: Callback changing the selected file index.
    private func stepperButton(
        systemImage: String,
        help: LocalizedStringKey,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10.5, weight: .semibold))
                .frame(width: 24, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .opacity(enabled ? 1 : 0.32)
        .disabled(!enabled)
        .help(help)
    }
}

/// Split-pane File Group preview body pairing a scrollable file-switcher sidebar with the rich file viewer.
private struct FileGroupPreviewBody: View {
    /// Active Quick Look session owning `fileGroupSelection`.
    let session: QuickLookSession
    /// Dismisses Quick Look when the user reveals or opens a file.
    let onDismiss: () -> Void

    var body: some View {
        /// Ordered member URLs in Finder's original selection order.
        let selection = session.fileGroupSelection
        /// Duplicate filename set used to display parent folder hints when needed.
        let duplicateNames = selection.duplicateFilenames

        HStack(spacing: 0) {
            // Left sidebar: selectable list of every member file in the group.
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(String(localized: "\(selection.urls.count) files"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    Text(verbatim: "↑↓")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .padding(.horizontal, 12)
                .frame(height: DesignTokens.QuickLook.fileDetailHeaderHeight)

                Divider().opacity(0.28)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(selection.urls.indices, id: \.self) { index in
                                /// Member file URL at `index`.
                                let fileURL = selection.urls[index]
                                FileGroupSidebarRow(
                                    url: fileURL,
                                    isSelected: index == selection.selectedIndex,
                                    showsParentFolder: duplicateNames.contains(fileURL.lastPathComponent)
                                ) {
                                    session.selectFile(at: index)
                                }
                                .id(index)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selection.selectedIndex) { _, newIndex in
                        withAnimation(.easeOut(duration: 0.14)) {
                            proxy.scrollTo(newIndex, anchor: .center)
                        }
                    }
                }
            }
            .frame(width: DesignTokens.QuickLook.fileGroupSidebarWidth)
            .background(Color.black.opacity(0.14))

            Divider().opacity(0.35)

            // Right detail pane: active file bar + rich content previewer.
            if let activeURL = selection.selectedURL {
                VStack(spacing: 0) {
                    activeFileHeader(url: activeURL)
                    Divider().opacity(0.28)
                    FileURLPreviewContent(
                        url: activeURL,
                        session: session,
                        onOpenOrReveal: onDismiss
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PreviewPlaceholderView(systemImage: "doc.on.doc", title: "File Not Found")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Renders the compact sub-header bar above the active member file's detail viewer.
    /// - Parameter url: Currently selected member file URL.
    private func activeFileHeader(url: URL) -> some View {
        /// Whether the selected file currently exists on disk.
        let exists = FileManager.default.fileExists(atPath: url.path)

        return HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 18, height: 18)

            Text(verbatim: url.lastPathComponent)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(url.path)

            Spacer(minLength: 8)

            if exists {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    onDismiss()
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Reveal in Finder")

                Button {
                    NSWorkspace.shared.open(url)
                    onDismiss()
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Open")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: DesignTokens.QuickLook.fileDetailHeaderHeight)
        .background(Color.black.opacity(0.08))
    }
}

/// One selectable file row inside the File Group sidebar with lazily loaded subtitle metadata.
private struct FileGroupSidebarRow: View {
    /// Local file URL represented by this row.
    let url: URL
    /// Whether this file is currently selected for preview.
    let isSelected: Bool
    /// Displays the parent folder name to distinguish identically named files in the same group.
    let showsParentFolder: Bool
    /// Invoked when the user clicks this row.
    let onSelect: () -> Void

    /// Hover state for subtle pointer feedback.
    @State private var isHovered = false
    /// Lazily loaded compact subtitle (byte size, kind, or missing indicator).
    @State private var subtitle: String = ""

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 9) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(verbatim: url.lastPathComponent)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(Color.primary.opacity(isSelected ? 1.0 : 0.86))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(isSelected ? .secondary : .tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(rowBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(DesignTokens.Brand.darkModeAccent)
                        .frame(width: 3, height: 20)
                        .padding(.leading, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .task(id: url) {
            subtitle = await Task.detached(priority: .utility) {
                Self.resolveSubtitle(for: url, showsParentFolder: showsParentFolder)
            }.value
        }
    }

    /// Row highlight fill responding to selection and hover states.
    private var rowBackground: Color {
        if isSelected {
            return DesignTokens.Brand.darkModeAccent.opacity(0.18)
        }
        if isHovered {
            return Color.white.opacity(0.06)
        }
        return .clear
    }

    /// Computes a concise secondary label off the main actor so large file groups stay responsive.
    /// - Parameters:
    ///   - url: Member file URL.
    ///   - showsParentFolder: Whether to include the parent folder name for disambiguation.
    private nonisolated static func resolveSubtitle(for url: URL, showsParentFolder: Bool) -> String {
        /// Optional parent directory name for identically named sibling items.
        let parentHint = showsParentFolder ? url.deletingLastPathComponent().lastPathComponent : nil
        guard FileManager.default.fileExists(atPath: url.path) else {
            return [parentHint, String(localized: "File Not Found")].compactMap { $0 }.joined(separator: " · ")
        }
        /// Resource attributes distinguishing regular files, folders, and app packages.
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey, .localizedTypeDescriptionKey])
        /// Concise size or kind descriptor.
        let detail: String?
        if values?.isDirectory == true {
            detail = values?.isPackage == true ? values?.localizedTypeDescription : String(localized: "Folder")
        } else if let size = values?.fileSize {
            detail = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        } else {
            detail = values?.localizedTypeDescription
        }
        return [parentHint, detail].compactMap { $0 }.joined(separator: " · ")
    }
}
