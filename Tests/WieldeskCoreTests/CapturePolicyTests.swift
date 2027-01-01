import XCTest
@testable import WieldeskCore

final class CapturePolicyTests: XCTestCase {
    private func conditions(_ change: (inout CaptureConditions) -> Void = { _ in }) -> CaptureConditions {
        var conditions = CaptureConditions()
        conditions.isConnected = true
        conditions.isWindowKey = true
        conditions.isAppActive = true
        conditions.hasPermission = true
        change(&conditions)
        return conditions
    }

    func testAnActiveConnectedWindowCaptures() {
        let state = CaptureState(conditions())

        XCTAssertEqual(state, .captured)
        XCTAssertTrue(state.wantsTap)
        XCTAssertTrue(state.sendsKeys)
    }

    func testAnythingInFrontOfTheSessionEndsTheCapture() {
        let changes: [(inout CaptureConditions) -> Void] = [
            { $0.isConnected = false }, { $0.isWindowKey = false }, { $0.isAppActive = false },
            { $0.hasSheet = true }, { $0.isMenuOpen = true }, { $0.isUserSessionActive = false }
        ]
        for (index, change) in changes.enumerated() {
            let state = CaptureState(conditions(change))

            XCTAssertEqual(state, .inactive, "change \(index)")
            XCTAssertFalse(state.wantsTap)
            XCTAssertFalse(state.sendsKeys)
        }
    }

    func testAfterTheReleaseShortcutKeysStayLocal() {
        let state = CaptureState(conditions { $0.isReleasedByUser = true })

        XCTAssertEqual(state, .releasedByUser)
        XCTAssertFalse(state.wantsTap)
        XCTAssertFalse(state.sendsKeys)
    }

    func testWithoutPermissionKeysGoThroughTheWindow() {
        let state = CaptureState(conditions { $0.hasPermission = false })

        XCTAssertEqual(state, .limited(.needsPermission))
        XCTAssertFalse(state.wantsTap)
        XCTAssertTrue(state.sendsKeys)
    }

    func testSecureInputKeepsTheTapForLater() {
        let state = CaptureState(conditions { $0.isSecureInputOn = true })

        XCTAssertEqual(state, .limited(.secureInput))
        XCTAssertTrue(state.wantsTap)
    }

    func testAFailedTapIsNotTriedForever() {
        let state = CaptureState(conditions { $0.hasTapFailed = true })

        XCTAssertEqual(state, .limited(.tapFailed))
        XCTAssertFalse(state.wantsTap)
        XCTAssertTrue(state.sendsKeys)
    }
}
