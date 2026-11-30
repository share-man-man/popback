// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

@MainActor
struct PastingSettingsTab: View {
    @Environment(AppState.self) private var appState
    @AppStorage(PasteService.alwaysPlainTextDefaultsKey) private var alwaysPastePlainText: Bool = false

    /// Binding bridged to the shared Direct Paste permission monitor.
    private var pasteIntoActiveAppBinding: Binding<Bool> {
        Binding(
            get: { appState.directPastePermission.isEnabled },
            set: { isOn in
                appState.directPastePermission.setEnabled(isOn)
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $alwaysPastePlainText) {
                    Text("Always Paste as Plain Text")
                    Text("Removes fonts, colors, and links from rich text and HTML clips, pasting only the text.")
                        + Text(verbatim: " ")
                        + Text("Hold \u{21e7} while pasting to switch for a single paste.")
                }

                Toggle(isOn: pasteIntoActiveAppBinding) {
                    Text("Paste into the Active App")
                    Text("Clicking a clip or pressing Return pastes it where you were typing. When off, the clip is only copied.")
                }

                if appState.directPastePermission.needsAttention {
                    LabeledContent {
                        Button("Open Accessibility Settings\u{2026}") {
                            DirectPaste.openAccessibilitySettingsWithPrompt()
                        }
                    } label: {
                        Label("Accessibility permission is off, so clips are only copied.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("If \(Bundle.main.appName) isn't in the list, add it with the + button.")
                    }

                    LabeledContent {
                        Button("Reset & Re-authorize\u{2026}") {
                            appState.directPastePermission.resetAndOpenAccessibilitySettings()
                        }
                        .disabled(appState.directPastePermission.isResettingPermission)
                    } label: {
                        Text("Already enabled after an update?")
                        if appState.directPastePermission.lastManualResetFailed || appState.directPastePermission.didAutoResetFail {
                            Text("Automatic reset couldn’t clear the previous entry. Select \(Bundle.main.appName) in Accessibility, remove it with the \u{2212} button, then add it again with +.")
                        } else {
                            Text("Clear the previous version’s stale Accessibility entry and request fresh permission for this version.")
                        }
                    }
                }
            }
        }
        // DirectPastePermissionMonitor updates live via the debounced
        // `com.apple.accessibility.api` notification; avoid a tight polling loop
        // that could query `AXIsProcessTrusted()` mid-commit and poison HIServices's cache.
        .onAppear {
            appState.directPastePermission.refresh()
        }
    }
}
