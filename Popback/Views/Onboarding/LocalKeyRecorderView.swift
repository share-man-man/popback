// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit

/// A compact recorder control for the panel-local Quick Look key.
/// Click to record, press any key to assign it, Escape to cancel.
struct LocalKeyRecorderView: View {
    /// Optional callback invoked whenever the recording state starts or ends.
    var onRecordingChange: ((Bool) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var isRecording = false
    @State private var currentKeyCode: UInt16 = QuickLookKeySetting.keyCode
    @State private var eventMonitor: Any?

    /// Corner radius aligned with macOS shortcut recorder controls.
    private let cornerRadius: CGFloat = 6

    var body: some View {
        Button(action: toggleRecording) {
            Text(isRecording ? String(localized: "Press a key…") : QuickLookKeySetting.displayName(for: currentKeyCode))
                .font(.system(size: 12, weight: isRecording ? .regular : .medium))
                .foregroundStyle(isRecording ? Color.secondary : Color.primary)
                .frame(minWidth: 64, minHeight: 22)
                .padding(.horizontal, 10)
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .shadow(color: .black.opacity(0.06), radius: 1, y: 0.5)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .strokeBorder(
                            isRecording ? DesignTokens.Brand.accent(for: colorScheme) : Color.primary.opacity(0.16),
                            lineWidth: isRecording ? 1.5 : 1
                        )
                )
        }
        .buttonStyle(.plain)
        .help("Click, then press a key to use for Quick Look preview")
        .onAppear {
            currentKeyCode = QuickLookKeySetting.keyCode
        }
        .onDisappear {
            stopRecording()
        }
    }

    /// Toggles keyboard capture on or off when the button is clicked.
    private func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    /// Installs a local key-down monitor to capture a single non-reserved key.
    private func startRecording() {
        isRecording = true
        onRecordingChange?(true)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            /// Virtual key code from the incoming AppKit key event.
            let keyCode = event.keyCode
            MainActor.assumeIsolated {
                // Escape cancels recording without changing the saved key.
                if keyCode == 53 {
                    stopRecording()
                    return
                }
                guard !QuickLookKeySetting.reservedKeyCodes.contains(keyCode),
                      QuickLookKeySetting.hasKnownName(keyCode) else {
                    NSSound.beep()
                    return
                }
                QuickLookKeySetting.keyCode = keyCode
                currentKeyCode = keyCode
                stopRecording()
            }
            return nil
        }
    }

    /// Ends keyboard capture and removes the temporary local event monitor.
    private func stopRecording() {
        if isRecording {
            isRecording = false
            onRecordingChange?(false)
        }
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}
