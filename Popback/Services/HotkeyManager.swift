// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// Global shortcut to toggle the clipboard history panel.
    static let toggleHistoryPanel = Self(
        "toggleHistoryPanel",
        initial: .init(.v, modifiers: [.shift, .command])
    )
    /// Global shortcut to start or end the Clip Queue (defaults to ⌃⌘C).
    static let toggleClipQueue = Self(
        "toggleClipQueue",
        initial: .init(.c, modifiers: [.control, .command])
    )
    /// Shortcut to clear unpinned history while the panel is open.
    static let clearHistory = Self(
        "clearHistory",
        initial: .init(.delete, modifiers: [.shift, .command])
    )
}
