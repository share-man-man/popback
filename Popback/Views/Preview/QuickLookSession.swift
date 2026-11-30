import AppKit
import CoreGraphics
import Foundation
import Observation

/// Shared mutable state for an active Quick Look session, preserved across card switches
/// so the popover can smoothly animate between cards and track previewer-specific controls.
@MainActor
@Observable
final class QuickLookSession {
    /// Currently previewed clipboard record.
    var item: ClipboardItem
    /// Host screen `visibleFrame` in AppKit screen coordinates.
    var screenFrame: CGRect
    /// Visible history panel frame (excluding shadow bands) in AppKit screen coordinates.
    var visiblePanelFrame: CGRect
    /// Shared zoom state bound to `ZoomableImageView` for image clips and image files.
    let zoom: ImageZoomController
    /// File-selection state when previewing a multi-file File Group clip.
    var fileGroupSelection: FileGroupSelectionState
    /// Display mode toggle for Rich Text clips (Formatted vs Plain Text).
    var richTextMode: RichTextPreviewMode = .formatted
    /// Display mode toggle for HTML clips (Rendered vs Source).
    var htmlMode: HTMLPreviewMode = .rendered
    /// Active plain-text edit draft shared between `PlainTextClipPreviewer`'s toolbar and editor body.
    var editingDraft: String = ""
    /// Cached decoded `NSImage` for the current image clip so first-frame sizing has zero flash.
    var cachedClipImage: NSImage?
    /// Whether the currently rendered preview surface hosts a `ZoomableImageView`.
    var supportsZoom: Bool = false
    /// Human-readable active file metadata (size/kind) published by file previewers for the footer.
    var activeFileSummary: String?

    /// Creates a Quick Look session targeting `item`.
    /// - Parameters:
    ///   - item: Initial clipboard record to preview.
    ///   - screenFrame: Host screen `visibleFrame` in AppKit coordinates.
    ///   - visiblePanelFrame: Visible history panel frame in AppKit coordinates.
    ///   - zoom: Optional zoom controller instance; defaults to a fresh controller.
    init(
        item: ClipboardItem,
        screenFrame: CGRect = .zero,
        visiblePanelFrame: CGRect = .zero,
        zoom: ImageZoomController = ImageZoomController()
    ) {
        self.item = item
        self.screenFrame = screenFrame
        self.visiblePanelFrame = visiblePanelFrame
        self.zoom = zoom
        self.editingDraft = item.textContent ?? ""
        self.fileGroupSelection = Self.makeFileGroupSelection(for: item)
        self.cachedClipImage = Self.decodeClipImageIfNeeded(for: item)
        self.supportsZoom = Self.initialSupportsZoom(for: item, selectedFileURL: self.fileGroupSelection.selectedURL)
    }

    /// Switches the active Quick Look session to `newItem` while updating window geometry.
    /// - Parameters:
    ///   - newItem: Next clipboard item to preview.
    ///   - screenFrame: Current host screen `visibleFrame`.
    ///   - visiblePanelFrame: Current visible history panel frame.
    func update(item newItem: ClipboardItem, screenFrame: CGRect, visiblePanelFrame: CGRect) {
        self.screenFrame = screenFrame
        self.visiblePanelFrame = visiblePanelFrame
        guard newItem.id != item.id else { return }

        self.item = newItem
        self.fileGroupSelection = Self.makeFileGroupSelection(for: newItem)
        self.richTextMode = .formatted
        self.htmlMode = .rendered
        self.editingDraft = newItem.textContent ?? ""
        self.cachedClipImage = Self.decodeClipImageIfNeeded(for: newItem)
        self.activeFileSummary = nil
        self.supportsZoom = Self.initialSupportsZoom(for: newItem, selectedFileURL: fileGroupSelection.selectedURL)
    }

    /// Updates screen and panel geometry without resetting previewer state (e.g. during live layout resize).
    /// - Parameters:
    ///   - screenFrame: Updated host screen `visibleFrame`.
    ///   - visiblePanelFrame: Updated visible history panel frame.
    func updateGeometry(screenFrame: CGRect, visiblePanelFrame: CGRect) {
        self.screenFrame = screenFrame
        self.visiblePanelFrame = visiblePanelFrame
    }

    /// Whether the currently previewed clip is a multi-file File Group.
    var isFileGroup: Bool {
        item.contentType == .fileURL && fileGroupSelection.urls.count > 1
    }

    /// Active file URL when previewing either a single file or a file group.
    var activeFileURL: URL? {
        fileGroupSelection.selectedURL
    }

    /// Moves to the previous file in a File Group preview.
    /// - Returns: `true` if selection moved to another file.
    @discardableResult
    func selectPreviousFile() -> Bool {
        guard isFileGroup, fileGroupSelection.selectPrevious() else { return false }
        syncAfterFileSelectionChange()
        return true
    }

    /// Moves to the next file in a File Group preview.
    /// - Returns: `true` if selection moved to another file.
    @discardableResult
    func selectNextFile() -> Bool {
        guard isFileGroup, fileGroupSelection.selectNext() else { return false }
        syncAfterFileSelectionChange()
        return true
    }

    /// Selects a specific zero-based file index in a File Group preview.
    /// - Parameter index: Target index inside `fileGroupSelection.urls`.
    func selectFile(at index: Int) {
        guard isFileGroup, index != fileGroupSelection.selectedIndex else { return }
        fileGroupSelection.select(index: index)
        syncAfterFileSelectionChange()
    }

    /// Refreshes per-file footer summary and zoom capability whenever the active file changes.
    private func syncAfterFileSelectionChange() {
        activeFileSummary = nil
        supportsZoom = Self.initialSupportsZoom(for: item, selectedFileURL: fileGroupSelection.selectedURL)
    }

    /// Builds `FileGroupSelectionState` for `.fileURL` items and an empty state for other types.
    /// - Parameter item: Clipboard record being previewed.
    /// - Returns: Selection state starting at index `0`.
    private static func makeFileGroupSelection(for item: ClipboardItem) -> FileGroupSelectionState {
        guard item.contentType == .fileURL, let clip = FileClip(data: item.rawData) else {
            return FileGroupSelectionState(urls: [])
        }
        return FileGroupSelectionState(urls: clip.urls, selectedIndex: 0)
    }

    /// Synchronously decodes bitmap data for `.image` clips so the popover opens at the fitted aspect ratio.
    /// - Parameter item: Clipboard record being previewed.
    /// - Returns: Decoded `NSImage` for `.image` clips, or `nil` for other types.
    private static func decodeClipImageIfNeeded(for item: ClipboardItem) -> NSImage? {
        guard item.contentType == .image else { return nil }
        return NSImage(data: item.rawData)
    }

    /// Determines whether zoom controls and shortcuts should be enabled for `item` and its active file.
    /// - Parameters:
    ///   - item: Active clipboard item.
    ///   - selectedFileURL: Active local file URL when `item` is `.fileURL`.
    /// - Returns: `true` when the active preview surface displays an image.
    private static func initialSupportsZoom(for item: ClipboardItem, selectedFileURL: URL?) -> Bool {
        if item.contentType == .image {
            return true
        }
        if item.contentType == .fileURL, let selectedFileURL {
            return FilePreviewCategory.classify(url: selectedFileURL) == .image
        }
        return false
    }
}
