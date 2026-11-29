// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ServiceManagement

/// Normalized representation of `SMAppService.Status` for UI presentation and testing.
enum LaunchAtLoginStatus: Equatable, Sendable {
    /// Launch at login is not registered or unavailable.
    case disabled
    /// Launch at login is active.
    case enabled
    /// Registered, but macOS requires explicit user approval in Login Items.
    case requiresApproval

    /// Creates a normalized status from a macOS `SMAppService.Status` value.
    /// - Parameter serviceStatus: Live status reported by `SMAppService.mainApp`.
    init(serviceStatus: SMAppService.Status) {
        switch serviceStatus {
        case .enabled:
            self = .enabled
        case .requiresApproval:
            self = .requiresApproval
        case .notRegistered, .notFound:
            self = .disabled
        @unknown default:
            self = .disabled
        }
    }

    /// Whether the Launch at Login switch should render in the on position.
    var isToggleOn: Bool {
        switch self {
        case .enabled, .requiresApproval:
            return true
        case .disabled:
            return false
        }
    }
}

/// Typed failure states raised when toggling Launch at Login.
enum LaunchAtLoginError: Equatable, Sendable {
    /// Calling `SMAppService.register()` threw an error.
    case enableFailed
    /// Calling `SMAppService.unregister()` threw an error.
    case disableFailed
}

/// Abstraction over `SMAppService.mainApp` so launch-at-login logic can be unit tested.
@MainActor
protocol LaunchAtLoginBackend: AnyObject {
    /// Reads the current launch-at-login status from the operating system.
    func currentStatus() -> LaunchAtLoginStatus
    /// Registers the application to launch automatically at login.
    func register() throws
    /// Unregisters the application from launching at login.
    func unregister() throws
    /// Opens System Settings directly to the Login Items pane.
    func openSystemSettings()
}

/// Production backend backed by `SMAppService.mainApp`.
@MainActor
final class MainAppLaunchAtLoginBackend: LaunchAtLoginBackend {
    /// Reads the live registration status of the main app bundle.
    func currentStatus() -> LaunchAtLoginStatus {
        LaunchAtLoginStatus(serviceStatus: SMAppService.mainApp.status)
    }

    /// Registers the main app with Service Management.
    func register() throws {
        try SMAppService.mainApp.register()
    }

    /// Unregisters the main app from Service Management.
    func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    /// Opens System Settings > General > Login Items.
    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Coordinates the "Launch at Login" state across Onboarding and Settings.
@MainActor
@Observable
final class LaunchAtLoginService {
    /// Live login item status reflected in both Onboarding and Settings.
    private(set) var status: LaunchAtLoginStatus
    /// Last toggle failure, cleared on the next successful change or status update.
    private(set) var lastError: LaunchAtLoginError?

    /// Underlying system or mock Service Management backend.
    @ObservationIgnored private let backend: LaunchAtLoginBackend
    /// App-activation observer used to resync state after returning from System Settings.
    @ObservationIgnored private var activeObserver: NSObjectProtocol?

    /// Whether the Launch at Login toggle is currently on.
    var isEnabled: Bool {
        status.isToggleOn
    }

    /// Creates a launch-at-login coordinator.
    /// - Parameter backend: Backend implementing system registration; defaults to `SMAppService.mainApp`.
    init(backend: LaunchAtLoginBackend = MainAppLaunchAtLoginBackend()) {
        self.backend = backend
        self.status = backend.currentStatus()
    }

    /// Starts observing application activation so changes made in System Settings stay in sync.
    func start() {
        guard activeObserver == nil else { return }
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
        refresh()
    }

    /// Synchronizes `status` with the backend.
    func refresh() {
        /// Latest status reported by the backend.
        let latestStatus = backend.currentStatus()
        if status != latestStatus {
            status = latestStatus
            // Clear stale failure feedback once system state settles to a new value.
            lastError = nil
        } else if latestStatus == .enabled {
            lastError = nil
        }
    }

    /// Registers or unregisters the app as a login item.
    /// - Parameter enabled: Desired launch-at-login state.
    func setEnabled(_ enabled: Bool) {
        lastError = nil
        do {
            if enabled {
                try backend.register()
            } else {
                try backend.unregister()
            }
            status = backend.currentStatus()
        } catch {
            status = backend.currentStatus()
            lastError = enabled ? .enableFailed : .disableFailed
        }
    }

    /// Opens System Settings to Login Items so the user can approve or adjust the entry.
    func openSystemSettings() {
        backend.openSystemSettings()
    }
}
