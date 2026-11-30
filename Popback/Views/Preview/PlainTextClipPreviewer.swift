import CoreGraphics
import SwiftUI

/// Dedicated previewer for plain-text and source-code clips, including inline editing (`⌘E` / `⌘S`).
@MainActor
struct PlainTextClipPreviewer: ClipPreviewer {
    /// Canonical previewer identifier.
    let id: ClipPreviewerID = .plainText

    /// Matches plain-text clipboard items.
    /// - Parameter item: Candidate clipboard item.
    func matches(_ item: ClipboardItem) -> Bool {
        item.contentType == .plainText
    }

    /// Sizes the popover proportionally to text line count and width.
    /// - Parameters:
    ///   - item: Plain-text clipboard item.
    ///   - session: Active Quick Look session.
    ///   - maxSize: Maximum allowed popover dimensions.
    func preferredSize(for item: ClipboardItem, session: QuickLookSession, maxSize: CGSize) -> CGSize {
        /// Text payload used to estimate natural popover size.
        let text = item.textContent ?? ""
        return ClipPreviewRouting.preferredTextBubbleSize(for: text, maxSize: maxSize)
    }

    /// Returns character and line counts for the footer.
    /// - Parameters:
    ///   - item: Plain-text clipboard item.
    ///   - session: Active Quick Look session.
    func footerMetadata(for item: ClipboardItem, session: QuickLookSession) -> String {
        /// Plain text string stored on the clip.
        let text = item.textContent ?? ""
        /// Character count formatted for the user's locale.
        let charCount = text.count
        /// Line count for multi-line awareness.
        let lineCount = max(1, text.components(separatedBy: .newlines).count)
        if lineCount > 1 {
            return String(localized: "\(charCount) chars") + " · " + String(localized: "\(lineCount) lines")
        }
        return String(localized: "\(charCount) chars")
    }

    /// Provides the Edit pencil button or active Cancel/Save buttons in the Quick Look toolbar.
    /// - Parameter context: Active preview context.
    func makeToolbarAccessory(context: ClipPreviewContext) -> AnyView? {
        guard AppState.canEdit(context.item) else { return nil }
        return AnyView(
            PlainTextEditToolbarAccessory(
                item: context.item,
                session: context.session,
                appState: context.appState
            )
        )
    }

    /// Builds the plain-text viewer or inline editor body view.
    /// - Parameter context: Active preview context.
    func makeContentView(context: ClipPreviewContext) -> AnyView {
        AnyView(
            PlainTextPreviewBody(
                item: context.item,
                session: context.session,
                appState: context.appState
            )
        )
    }
}

/// Toolbar controls toggling inline plain-text editing and committing or cancelling edits.
private struct PlainTextEditToolbarAccessory: View {
    /// Plain-text clip being edited.
    let item: ClipboardItem
    /// Active session storing the live `editingDraft`.
    let session: QuickLookSession
    /// Shared app state coordinating `editingClipID` and undoable saves.
    let appState: AppState

    /// Whether this clip is actively in edit mode.
    private var isEditing: Bool {
        appState.editingClipID == item.id
    }

    /// Whether the draft differs from the saved clip and contains non-whitespace text.
    private var canSave: Bool {
        session.editingDraft != (item.textContent ?? "")
            && !session.editingDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        if isEditing {
            HStack(spacing: 6) {
                Button("Cancel") {
                    appState.cancelEdit()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .frame(height: 28)

                Button {
                    appState.saveEdit(item, text: session.editingDraft)
                } label: {
                    Text("Save")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(DesignTokens.Brand.darkModeAccent.opacity(canSave ? 0.92 : 0.25))
                        .foregroundStyle(.white.opacity(canSave ? 1 : 0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!canSave)
                .keyboardShortcut("s", modifiers: .command)
                .help("Save (\u{2318}S)")
            }
        } else {
            Button {
                session.editingDraft = item.textContent ?? ""
                appState.editingClipID = item.id
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Edit Text (\u{2318}E)")
        }
    }
}

/// View rendering plain text in read-only or inline editing mode.
private struct PlainTextPreviewBody: View {
    /// Plain-text clip being displayed or edited.
    let item: ClipboardItem
    /// Active session holding the shared `editingDraft`.
    @Bindable var session: QuickLookSession
    /// Shared app state driving `editingClipID`.
    let appState: AppState
    /// Cached code-likeness flag selecting monospaced vs proportional typography.
    @State private var isCodeLike = false

    /// Whether this clip is actively in inline edit mode.
    private var isEditing: Bool {
        appState.editingClipID == item.id
    }

    var body: some View {
        Group {
            if isEditing {
                EditableTextView(
                    text: $session.editingDraft,
                    isMonospaced: isCodeLike,
                    fontSize: 14,
                    lineSpacing: 5
                )
            } else {
                SelectableTextView(
                    text: item.textContent ?? "...",
                    isMonospaced: isCodeLike,
                    fontSize: 14,
                    lineSpacing: 5
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item.id) {
            /// Raw text evaluated once per clip for monospaced code formatting.
            let text = item.textContent ?? ""
            isCodeLike = TextCodeDetector.isCodeLike(text)
            if isEditing {
                session.editingDraft = text
            }
        }
        .onChange(of: isEditing) { _, editing in
            if editing {
                session.editingDraft = item.textContent ?? ""
            }
        }
    }
}
