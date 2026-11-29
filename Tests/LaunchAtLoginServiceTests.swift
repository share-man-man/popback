// Modified for Popback on 2026-11-29. SPDX-License-Identifier: GPL-3.0-only
import ServiceManagement
import XCTest

@MainActor
private final class MockLaunchAtLoginBackend: LaunchAtLoginBackend {
    /// Simulated OS registration status returned by `currentStatus()`.
    var status: LaunchAtLoginStatus = .disabled
    /// Optional status applied when `register()` succeeds.
    var statusAfterRegister: LaunchAtLoginStatus = .enabled
    /// Error thrown by `register()` when non-nil.
    var registerError: Error?
    /// Error thrown by `unregister()` when non-nil.
    var unregisterError: Error?
    /// Number of times `openSystemSettings()` was invoked.
    var openSettingsCallCount = 0

    func currentStatus() -> LaunchAtLoginStatus {
        status
    }

    func register() throws {
        if let registerError {
            throw registerError
        }
        status = statusAfterRegister
    }

    func unregister() throws {
        if let unregisterError {
            throw unregisterError
        }
        status = .disabled
    }

    func openSystemSettings() {
        openSettingsCallCount += 1
    }
}

private enum MockLaunchError: Error {
    case rejected
}

@MainActor
final class LaunchAtLoginServiceTests: XCTestCase {
    func testStatusMappingFromServiceManagement() {
        XCTAssertEqual(LaunchAtLoginStatus(serviceStatus: .enabled), .enabled)
        XCTAssertTrue(LaunchAtLoginStatus.enabled.isToggleOn)

        XCTAssertEqual(LaunchAtLoginStatus(serviceStatus: .requiresApproval), .requiresApproval)
        XCTAssertTrue(LaunchAtLoginStatus.requiresApproval.isToggleOn)

        XCTAssertEqual(LaunchAtLoginStatus(serviceStatus: .notRegistered), .disabled)
        XCTAssertEqual(LaunchAtLoginStatus(serviceStatus: .notFound), .disabled)
        XCTAssertFalse(LaunchAtLoginStatus.disabled.isToggleOn)
    }

    func testEnableAndDisableFlow() {
        /// Isolated in-memory backend avoiding system login items.
        let backend = MockLaunchAtLoginBackend()
        /// Service instance under test.
        let service = LaunchAtLoginService(backend: backend)

        XCTAssertFalse(service.isEnabled)
        XCTAssertNil(service.lastError)

        service.setEnabled(true)
        XCTAssertEqual(service.status, .enabled)
        XCTAssertTrue(service.isEnabled)
        XCTAssertNil(service.lastError)

        service.setEnabled(false)
        XCTAssertEqual(service.status, .disabled)
        XCTAssertFalse(service.isEnabled)
        XCTAssertNil(service.lastError)
    }

    func testRequiresApprovalKeepsToggleOnAndOpenSettingsForwards() {
        /// Backend simulating macOS requiring manual approval in Login Items.
        let backend = MockLaunchAtLoginBackend()
        backend.statusAfterRegister = .requiresApproval
        /// Service instance under test.
        let service = LaunchAtLoginService(backend: backend)

        service.setEnabled(true)
        XCTAssertEqual(service.status, .requiresApproval)
        XCTAssertTrue(service.isEnabled)
        XCTAssertNil(service.lastError)

        service.openSystemSettings()
        XCTAssertEqual(backend.openSettingsCallCount, 1)

        // Simulates user approving the entry in System Settings and returning to the app.
        backend.status = .enabled
        service.refresh()
        XCTAssertEqual(service.status, .enabled)
    }

    func testFailuresPreserveActualStateAndRecordTypedError() {
        /// Backend configured to reject registration and removal calls.
        let backend = MockLaunchAtLoginBackend()
        backend.registerError = MockLaunchError.rejected
        /// Service instance under test.
        let service = LaunchAtLoginService(backend: backend)

        service.setEnabled(true)
        XCTAssertEqual(service.status, .disabled)
        XCTAssertFalse(service.isEnabled)
        XCTAssertEqual(service.lastError, .enableFailed)

        // External approval clears the stale error on refresh.
        backend.status = .enabled
        service.refresh()
        XCTAssertEqual(service.status, .enabled)
        XCTAssertNil(service.lastError)

        backend.unregisterError = MockLaunchError.rejected
        service.setEnabled(false)
        XCTAssertEqual(service.status, .enabled)
        XCTAssertTrue(service.isEnabled)
        XCTAssertEqual(service.lastError, .disableFailed)
    }
}
