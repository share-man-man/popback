// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

extension Notification.Name {
    /// Mirrors KeyboardShortcuts' internal change notification so onboarding
    /// shortcut hints refresh live while the user edits shortcuts.
    static let popbackShortcutDidChange = Self("KeyboardShortcuts_shortcutByNameDidChange")
}

/// Three-step welcome tour introducing Popback's features and essential settings.
struct OnboardingView: View {
    /// Callback executed when the user completes or skips the welcome tour.
    let onFinish: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var step: OnboardingStep = .welcome
    @State private var transitionDirection: OnboardingTransitionDirection = .forward
    @State private var shortcutRefreshToken = 0
    @State private var isRecordingLocalKey = false

    var body: some View {
        VStack(spacing: 0) {
            stepContent
            footer
        }
        .frame(
            width: DesignTokens.Onboarding.windowSize.width,
            height: DesignTokens.Onboarding.windowSize.height
        )
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            appState.directPastePermission.refresh()
            appState.launchAtLogin.refresh()
        }
        .onChange(of: step) { _, newStep in
            if newStep == .setup {
                appState.directPastePermission.refresh()
                appState.launchAtLogin.refresh()
            }
            if newStep != .welcome {
                isRecordingLocalKey = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .popbackShortcutDidChange)) { _ in
            shortcutRefreshToken += 1
        }
    }

    // MARK: - Content

    /// Active step container with direction-aware transitions.
    private var stepContent: some View {
        ZStack {
            switch step {
            case .welcome:
                WelcomeStepView { recording in
                    isRecordingLocalKey = recording
                }
                .transition(stepTransition)
            case .setup:
                SetupStepView()
                    .transition(stepTransition)
            case .ready:
                ReadyStepView(shortcutRefreshToken: shortcutRefreshToken)
                    .transition(stepTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    /// Direction-aware slide transition that degrades to opacity when Reduce Motion is enabled.
    private var stepTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        switch transitionDirection {
        case .forward:
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        case .backward:
            return .asymmetric(
                insertion: .move(edge: .leading).combined(with: .opacity),
                removal: .move(edge: .trailing).combined(with: .opacity)
            )
        }
    }

    // MARK: - Footer

    /// Persistent bottom bar with interactive step indicator, primary CTA, and Back/Skip action.
    private var footer: some View {
        VStack(spacing: 12) {
            OnboardingStepIndicator(currentStep: step) { destination in
                navigate(to: destination)
            }

            primaryActionButton

            secondaryActionButton
        }
        .padding(.horizontal, DesignTokens.Onboarding.horizontalPadding)
        .padding(.top, 10)
        .padding(.bottom, 18)
    }

    /// Primary forward button; disables Return shortcut while capturing a local key.
    @ViewBuilder
    private var primaryActionButton: some View {
        /// Visual label and warm accent styling for the primary CTA.
        let button = Button(action: advance) {
            (step.isLast ? Text("Start Using Popback") : Text("Continue"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: DesignTokens.Onboarding.primaryButtonHeight)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Onboarding.primaryButtonCornerRadius, style: .continuous)
                        .fill(DesignTokens.Onboarding.accent)
                        .shadow(color: .black.opacity(0.10), radius: 4, y: 2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Onboarding.primaryButtonCornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)

        if isRecordingLocalKey {
            button
        } else {
            button.keyboardShortcut(.defaultAction)
        }
    }

    /// Secondary button offering Skip on the opening step and Back on subsequent steps.
    private var secondaryActionButton: some View {
        Button {
            if let previous = step.previous {
                navigate(to: previous)
            } else {
                onFinish()
            }
        } label: {
            Text(step.isFirst ? "Skip" : "Back")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Navigation

    /// Moves to the next step, or finishes onboarding from the final step.
    private func advance() {
        if let next = step.next {
            navigate(to: next)
        } else {
            onFinish()
        }
    }

    /// Transitions to a specific step with matching animation direction.
    /// - Parameter destination: Target onboarding step.
    private func navigate(to destination: OnboardingStep) {
        guard destination != step else { return }
        transitionDirection = OnboardingTransitionDirection.direction(from: step, to: destination)
        /// Smooth ease animation or gentle crossfade under Reduce Motion.
        let animation: Animation = reduceMotion ? .easeInOut(duration: 0.18) : .easeInOut(duration: 0.24)
        withAnimation(animation) {
            step = destination
        }
    }
}
