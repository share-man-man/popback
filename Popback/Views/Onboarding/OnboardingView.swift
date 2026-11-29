// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import SwiftData
import KeyboardShortcuts

extension Notification.Name {
    /// Mirrors KeyboardShortcuts' internal change notification so the keycap
    /// display can refresh live while the user records a new shortcut.
    static let popbackShortcutDidChange = Self("KeyboardShortcuts_shortcutByNameDidChange")
}

private enum OnboardingStep: Int, CaseIterable {
    case welcome
    case shortcuts
    case directPaste
    case ready

    var next: Self? {
        Self(rawValue: rawValue + 1)
    }

    var previous: Self? {
        Self(rawValue: rawValue - 1)
    }
}

struct OnboardingView: View {
    let onFinish: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(DirectPaste.enabledDefaultsKey) private var pasteIntoActiveApp = false
    @State private var step: OnboardingStep = .welcome
    @State private var panelShortcutRefresh = 0
    @State private var transferMessage = ""
    @State private var showTransferAlert = false

    /// Primary blue from the Popback app icon's center card.
    private let accent = Color(red: 0.122, green: 0.459, blue: 0.965)

    /// Lighter highlight blue from the top of the app icon's center card gradient.
    private let accentHighlight = Color(red: 0.220, green: 0.600, blue: 1.0)

    /// Rose accent from the app icon's left card, used on decorative preview tags.
    private let secondaryAccent = Color(red: 0.882, green: 0.114, blue: 0.282)

    private var directPasteSetupState: DirectPasteSetupState {
        DirectPasteSetupState(
            isEnabled: pasteIntoActiveApp,
            hasPermission: appState.directPastePermission.hasPermission
        )
    }

    private var pasteIntoActiveAppBinding: Binding<Bool> {
        Binding(
            get: { pasteIntoActiveApp },
            set: { isOn in
                pasteIntoActiveApp = isOn
                if isOn, !DirectPaste.hasPermission {
                    DirectPaste.requestPermission()
                }
                appState.directPastePermission.refresh(force: true)
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            hero
            content
            footer
        }
        .frame(width: 560, height: 720)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            appState.directPastePermission.refresh()
        }
        .onChange(of: step) { _, newStep in
            if newStep == .directPaste {
                appState.directPastePermission.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .popbackShortcutDidChange)) { _ in
            panelShortcutRefresh += 1
        }
        .alert("Import Backup", isPresented: $showTransferAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(transferMessage)
        }
    }

    // MARK: - Hero

    private var hero: some View {
        ZStack {
            heroBackground
            switch step {
            case .welcome:
                ZStack {
                    decorativeCards
                    appIcon(size: 108)
                }
                .transition(.opacity)
            case .shortcuts:
                appIcon(size: 84).transition(.opacity)
            case .directPaste:
                directPasteBadge.transition(.opacity)
            case .ready:
                doneBadge.transition(.opacity)
            }
        }
        .frame(height: step == .welcome ? 240 : 190)
        .frame(maxWidth: .infinity)
        .clipped()
        .overlay(alignment: .bottom) {
            Divider().opacity(0.5)
        }
        .animation(.easeInOut(duration: 0.25), value: step)
    }

    private var heroBackground: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color(white: 0.14), Color(white: 0.11)]
                    : [Color(red: 0.957, green: 0.973, blue: 1.0), Color(red: 0.992, green: 0.996, blue: 1.0)],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [accent.opacity(colorScheme == .dark ? 0.22 : 0.16), .clear],
                center: .init(x: 0.18, y: -0.1), startRadius: 0, endRadius: 420
            )
            RadialGradient(
                colors: [accent.opacity(colorScheme == .dark ? 0.14 : 0.10), .clear],
                center: .init(x: 0.85, y: 0.0), startRadius: 0, endRadius: 380
            )
        }
    }

    private func appIcon(size: CGFloat) -> some View {
        // Load directly from the bundle asset catalog so in-place reinstalls
        // don't display a stale macOS IconServices cached icon.
        let image = Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage ?? NSImage()
        return Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: accent.opacity(0.35), radius: 16, y: 10)
    }

    private var directPasteBadge: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle()
                    .fill(LinearGradient(
                        colors: [accentHighlight, accent],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .frame(width: 72, height: 72)
                    .shadow(color: accent.opacity(0.4), radius: 14, y: 8)
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }

            if directPasteSetupState == .ready {
                Circle()
                    .fill(Color(nsColor: .systemGreen))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2)
                    )
                    .offset(x: 3, y: 3)
                    .transition(.scale.combined(with: .opacity))
            } else if directPasteSetupState == .needsPermission {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 24, height: 24)
                    .overlay(
                        Image(systemName: "exclamationmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2)
                    )
                    .offset(x: 3, y: 3)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: directPasteSetupState)
    }

    private var doneBadge: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: [accentHighlight, accent],
                    startPoint: .top, endPoint: .bottom
                ))
                .frame(width: 72, height: 72)
                .shadow(color: accent.opacity(0.4), radius: 14, y: 8)
            Image(systemName: "checkmark")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(.white)
        }
    }

    private var decorativeCards: some View {
        ZStack {
            miniCard(tag: String(localized: "TEXT"), tint: accent, width: 120)
                .rotationEffect(.degrees(-7))
                .offset(x: -180, y: -42)
            miniCard(tag: String(localized: "LINK"), tint: secondaryAccent, width: 132)
                .rotationEffect(.degrees(6))
                .offset(x: 182, y: -30)
            miniCard(tag: nil, tint: .clear, width: 104)
                .rotationEffect(.degrees(4))
                .offset(x: -150, y: 68)
                .opacity(0.75)
            miniCard(tag: nil, tint: .clear, width: 96)
                .rotationEffect(.degrees(-5))
                .offset(x: 150, y: 74)
                .opacity(0.75)
        }
    }

    private func miniCard(tag: String?, tint: Color, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let tag {
                Text(tag)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(tint.opacity(0.12)))
            }
            barLine(widthRatio: 1.0)
            barLine(widthRatio: 0.6)
        }
        .padding(10)
        .frame(width: width, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.10), radius: 9, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }

    private func barLine(widthRatio: CGFloat) -> some View {
        GeometryReader { proxy in
            Capsule()
                .fill(Color.primary.opacity(0.10))
                .frame(width: proxy.size.width * widthRatio, height: 4)
        }
        .frame(height: 4)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        ZStack {
            switch step {
            case .welcome: welcomeStep.transition(stepTransition)
            case .shortcuts: shortcutStep.transition(stepTransition)
            case .directPaste: directPasteStep.transition(stepTransition)
            case .ready: readyStep.transition(stepTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeInOut(duration: 0.25), value: step)
    }

    private var stepTransition: AnyTransition {
        .asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        )
    }

    private var welcomeStep: some View {
        VStack(spacing: 0) {
            Text("Welcome to \(Text(verbatim: "Popback").foregroundStyle(accent))")
                .font(.system(size: 27, weight: .bold))
                .padding(.top, 28)
            Text("Everything you copy, saved automatically.\nFind it and paste it again whenever you need.")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 9)

            VStack(spacing: 6) {
                featureRow(
                    symbol: "square.on.square",
                    title: "Clipboard history as cards",
                    detail: "Text, links, images, files & colors. One click to copy back."
                )
                featureRow(
                    symbol: "star",
                    title: "Pinboards for keepers",
                    detail: "Drag frequently used clips to boards so they never expire."
                )
                featureRow(
                    symbol: "lock",
                    title: "100% local & private",
                    detail: "No account, no cloud, no telemetry. Your data stays on this Mac."
                )
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, 44)
    }

    private func featureRow(symbol: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 9)
                .fill(accent.opacity(colorScheme == .dark ? 0.18 : 0.09))
                .frame(width: 34, height: 34)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(accent)
                )
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Step 2: Shortcuts

    private var shortcutStep: some View {
        VStack(spacing: 0) {
            Text("One shortcut away")
                .font(.system(size: 27, weight: .bold))
                .padding(.top, 24)
            Text("Press this anywhere, in any app,\nto open your clipboard history.")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 9)

            HStack(spacing: 12) {
                ForEach(panelShortcutKeycaps, id: \.symbol) { cap in
                    keycap(symbol: cap.symbol, name: cap.name)
                }
            }
            .padding(.top, 22)
            .id(panelShortcutRefresh)

            VStack(spacing: 10) {
                shortcutRow(
                    title: "Open Popback",
                    detail: "Works globally, in any app.",
                    info: "Combine at least one of \u{2318}, \u{2325} or \u{2303} with a key, like \u{2325}V or \u{2303}\u{21e7}P. Function keys (F1\u{2013}F12) work on their own. Shift alone isn't supported by macOS."
                ) {
                    KeyboardShortcuts.Recorder(for: .toggleHistoryPanel)
                }
                shortcutRow(
                    title: "Preview a clip",
                    detail: "Full-screen Quick Look for the selected card.",
                    info: "A single key with no modifiers. It only works while the Popback panel is open, so it won't clash with other apps."
                ) {
                    LocalKeyRecorderView()
                }
                shortcutRow(
                    title: "Clip Queue",
                    detail: "Copy several things, then paste them in order.",
                    info: "Optional. While the queue is on, everything you copy joins it, and each \u{2318}V pastes the next item in order."
                ) {
                    KeyboardShortcuts.Recorder(for: .toggleClipQueue)
                }
            }
            .padding(.top, 22)
        }
        .padding(.horizontal, 44)
    }

    private var panelShortcutKeycaps: [(symbol: String, name: String)] {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: .toggleHistoryPanel) else {
            return [("⌘", "command"), ("⇧", "shift"), ("V", "")]
        }
        var caps: [(String, String)] = []
        let modifiers = shortcut.modifiers
        if modifiers.contains(.control) { caps.append(("⌃", "control")) }
        if modifiers.contains(.option) { caps.append(("⌥", "option")) }
        if modifiers.contains(.shift) { caps.append(("⇧", "shift")) }
        if modifiers.contains(.command) { caps.append(("⌘", "command")) }
        let keyLabel = shortcut.description.drop { "⌃⌥⇧⌘⇪".contains($0) }
        caps.append((String(keyLabel), ""))
        return caps
    }

    private func keycap(symbol: String, name: String) -> some View {
        VStack(spacing: 5) {
            Text(symbol)
                .font(.system(size: symbol.count > 1 ? 17 : 26, weight: name.isEmpty ? .semibold : .medium))
                .foregroundStyle(name.isEmpty ? accent : Color.primary)
            if !name.isEmpty {
                Text(name)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 66, height: 66)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.primary.opacity(0.12))
        )
    }

    private func shortcutRow<Control: View>(
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        info: LocalizedStringKey? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 13) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    if let info {
                        InfoHoverButton(text: info)
                    }
                }
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }

    // MARK: - Step 3: Direct Paste

    private var directPasteStep: some View {
        VStack(spacing: 0) {
            Text("Paste into the Active App")
                .font(.system(size: 27, weight: .bold))
                .padding(.top, 24)
            Text("Clicking a clip or pressing Return pastes it where you were typing. When off, the clip is only copied.")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 9)

            VStack(spacing: 12) {
                shortcutRow(
                    title: "Paste into the Active App",
                    detail: "Optional. You can change this anytime in Settings."
                ) {
                    Toggle("", isOn: pasteIntoActiveAppBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel(Text("Paste into the Active App"))
                }

                directPasteStatusCard
            }
            .padding(.top, 24)

            if directPasteSetupState == .needsPermission {
                Text("After the panel closes, Popback presses \u{2318}V for you. This needs Accessibility permission, which is used for nothing else.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 44)
        .animation(.easeInOut(duration: 0.2), value: directPasteSetupState)
    }

    @ViewBuilder
    private var directPasteStatusCard: some View {
        switch directPasteSetupState {
        case .disabled:
            hintRow(symbol: "lock.shield") {
                Text("After the panel closes, Popback presses \u{2318}V for you. This needs Accessibility permission, which is used for nothing else.")
            } action: { EmptyView() }

        case .needsPermission:
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 13) {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(Color.orange.opacity(colorScheme == .dark ? 0.20 : 0.12))
                        .frame(width: 34, height: 34)
                        .overlay(
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.orange)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Accessibility permission is off, so clips are only copied.")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("If \(Bundle.main.appName) isn't in the list, add it with the + button.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }

                Button {
                    DirectPaste.openAccessibilitySettingsWithPrompt()
                } label: {
                    Text("Open Accessibility Settings\u{2026}")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(Color.orange.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        )
                }
                .buttonStyle(.plain)
                .padding(.leading, 47)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.orange.opacity(colorScheme == .dark ? 0.10 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.orange.opacity(colorScheme == .dark ? 0.28 : 0.22))
            )

        case .ready:
            HStack(spacing: 13) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color(nsColor: .systemGreen).opacity(colorScheme == .dark ? 0.20 : 0.12))
                    .frame(width: 34, height: 34)
                    .overlay(
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color(nsColor: .systemGreen))
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Direct paste is ready")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Accessibility permission is on. Clicking a clip will paste it automatically.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .systemGreen).opacity(colorScheme == .dark ? 0.10 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color(nsColor: .systemGreen).opacity(colorScheme == .dark ? 0.28 : 0.22))
            )
        }
    }

    // MARK: - Step 4: Ready

    private var readyStep: some View {
        VStack(spacing: 0) {
            Text("You're all set")
                .font(.system(size: 27, weight: .bold))
                .padding(.top, 28)
            Text("Copy something, press \(Text(verbatim: currentPanelShortcutText).bold().foregroundStyle(Color.primary)), and it'll be there.\nPopback runs quietly in your menu bar.")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.top, 9)

            VStack(spacing: 10) {
                // The menu bar icon itself, so the hint matches what is in the menu bar.
                hintRow(icon: Image(DesignTokens.MenuBar.iconAssetName)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22)
                ) {
                    Text("Find Popback anytime via the \(Text("Popback icon").bold().foregroundStyle(Color.primary)) in your menu bar. History, pinboards and settings live there.")
                } action: { EmptyView() }
                hintRow(symbol: "square.and.arrow.down") {
                    Text("Restore your Popback history from a Popback backup.")
                } action: {
                    Button("Import…") { importBackup() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(accent.opacity(colorScheme == .dark ? 0.18 : 0.09))
                        )
                }
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, 44)
    }

    private var currentPanelShortcutText: String {
        KeyboardShortcuts.getShortcut(for: .toggleHistoryPanel)?.description ?? "⌘⇧V"
    }

    /// A hint row with an SF Symbol in its tile.
    /// - Parameters:
    ///   - symbol: SF Symbol name shown in the tile
    ///   - content: the hint text
    ///   - action: a control shown at the trailing edge
    private func hintRow<Content: View, Action: View>(
        symbol: String,
        @ViewBuilder content: () -> Content,
        @ViewBuilder action: () -> Action
    ) -> some View {
        hintRow(
            icon: Image(systemName: symbol).font(.system(size: 15, weight: .medium)),
            content: content,
            action: action
        )
    }

    /// A hint row: an icon in a tinted tile, the hint text, and an optional control.
    /// - Parameters:
    ///   - icon: view shown in the tile, tinted with the accent color
    ///   - content: the hint text
    ///   - action: a control shown at the trailing edge
    private func hintRow<Icon: View, Content: View, Action: View>(
        icon: Icon,
        @ViewBuilder content: () -> Content,
        @ViewBuilder action: () -> Action
    ) -> some View {
        HStack(spacing: 13) {
            RoundedRectangle(cornerRadius: 9)
                .fill(accent.opacity(colorScheme == .dark ? 0.18 : 0.09))
                .frame(width: 34, height: 34)
                .overlay(
                    icon
                        .foregroundStyle(accent)
                )
            content()
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            action()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }

    private func importBackup() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = String(localized: "Import Popback Backup")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let summary = try TransferService.importDocument(data, context: modelContext)
            appState.clipboardMonitor.loadExcludedApps()
            appState.clipboardMonitor.refreshLatestItems()
            transferMessage = summary.localizedMessage
        } catch {
            transferMessage = String(localized: "Import failed: \(error.localizedDescription)")
        }
        showTransferAlert = true
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 14) {
            HStack(spacing: 7) {
                ForEach(OnboardingStep.allCases, id: \.self) { item in
                    Circle()
                        .fill(item == step ? accent : Color.primary.opacity(0.14))
                        .frame(width: 7, height: 7)
                }
            }
            Button(action: advance) {
                (step == .ready ? Text("Start Using Popback") : Text("Continue"))
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(LinearGradient(
                                colors: [accentHighlight, accent],
                                startPoint: .top, endPoint: .bottom
                            ))
                            .shadow(color: accent.opacity(0.30), radius: 8, y: 4)
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)

            Button("Back") {
                if let previous = step.previous {
                    withAnimation { step = previous }
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.secondary)
            .opacity(step != .welcome ? 1 : 0)
            .disabled(step == .welcome)
        }
        .padding(.horizontal, 44)
        .padding(.bottom, 20)
    }

    private func advance() {
        if let next = step.next {
            withAnimation { step = next }
        } else {
            onFinish()
        }
    }
}
