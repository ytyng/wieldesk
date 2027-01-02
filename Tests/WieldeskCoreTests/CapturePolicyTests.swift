import XCTest
@testable import WieldeskCore

final class CapturePolicyTests: XCTestCase {
    private func conditions(_ change: (inout CaptureConditions) -> Void = { _ in }) -> CaptureConditions {
        var conditions = CaptureConditions()
        conditions.isConnected = true
        conditions.isWindowKey = true
        conditions.isAppActive = true
        conditions.hasPermission = true
        conditions.giveKeys()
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

    func testKeysStayLocalUntilTheUserGivesThem() {
        for hasPermission in [true, false] {
            let state = CaptureState(conditions {
                $0.takeKeysBack()
                $0.hasPermission = hasPermission
            })

            XCTAssertEqual(state, .released)
            XCTAssertFalse(state.wantsTap)
            XCTAssertFalse(state.sendsKeys)
        }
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

    // MARK: Who has the keys

    private let start = Date(timeIntervalSince1970: 0)

    func testANewConnectionDoesNotCapture() {
        var conditions = CaptureConditions()
        conditions.gotKeyboard(inFullScreen: false, at: start)

        XCTAssertFalse(conditions.wantsKeys)
    }

    func testANormalWindowNeedsAClickAgainAfterLosingTheKeyboard() {
        // Arrange
        var conditions = conditions()

        // Act
        conditions.lostKeyboard(at: start)
        conditions.gotKeyboard(inFullScreen: false, at: start)
        let wantsKeysOnReturn = conditions.wantsKeys
        conditions.giveKeys()

        // Assert
        XCTAssertFalse(wantsKeysOnReturn)
        XCTAssertTrue(conditions.wantsKeys)
    }

    func testFullScreenTakesTheKeysOnReturn() {
        var conditions = conditions()
        conditions.lostKeyboard(at: start)
        XCTAssertFalse(conditions.wantsKeys)

        conditions.gotKeyboard(inFullScreen: true, at: start)

        XCTAssertTrue(conditions.wantsKeys)
    }

    func testAClickThatComesBeforeTheKeyboardCounts() {
        var conditions = conditions { $0.takeKeysBack() }

        conditions.giveKeys()
        conditions.gotKeyboard(inFullScreen: false, at: start)

        XCTAssertTrue(conditions.wantsKeys)
    }

    func testAClickThatLeavesTheWindowBehindDoesNotCountLater() {
        for (isWindowKey, isAppActive) in [(false, false), (false, true)] {
            // Arrange
            var conditions = conditions { $0.takeKeysBack() }
            conditions.isWindowKey = isWindowKey
            conditions.isAppActive = isAppActive
            var plain = conditions

            // Act
            conditions.clickedPicture(bringsForward: false)
            conditions.gotKeyboard(inFullScreen: false, at: start)
            plain.clickedPicture(bringsForward: true)
            plain.gotKeyboard(inFullScreen: false, at: start)

            // Assert
            XCTAssertFalse(conditions.wantsKeys)
            XCTAssertTrue(plain.wantsKeys)
        }
    }

    func testAnyButtonGivesTheKeysInTheActiveWindow() {
        var conditions = conditions { $0.takeKeysBack() }

        conditions.clickedPicture(bringsForward: false)

        XCTAssertTrue(conditions.wantsKeys)
    }

    func testASheetGivesTheKeysBackUnlessAnotherAppCameInBetween() {
        // Arrange
        var stayed = conditions { $0.hasSheet = true }
        var left = stayed

        // Act
        stayed.lostKeyboard(at: start)
        left.lostKeyboard(at: start)
        left.isAppActive = false
        left.lostKeyboard(at: start)

        // Assert
        XCTAssertTrue(stayed.wantsKeys)
        XCTAssertFalse(left.wantsKeys)
    }

    func testAMenuDoesNotEndWhatWasOn() {
        var conditions = conditions { $0.isMenuOpen = true }
        XCTAssertEqual(CaptureState(conditions), .inactive)

        conditions.isMenuOpen = false

        XCTAssertEqual(CaptureState(conditions), .captured)
    }

    func testUnlockingGoesOnWhateverTheLockScreenTookFirst() {
        for losesKeyboardFirst in [true, false] {
            for comesBackFirst in [true, false] {
                // Arrange
                var conditions = conditions()

                // Act
                if losesKeyboardFirst { conditions.lostKeyboard(at: start) }
                conditions.lockedScreen(at: start + 1)
                if !losesKeyboardFirst { conditions.lostKeyboard(at: start + 1) }
                conditions.isAppActive = false
                conditions.isWindowKey = false
                if comesBackFirst { conditions.gotKeyboard(inFullScreen: false, at: start + 100) }
                conditions.unlockedScreen(at: start + 100)
                if !comesBackFirst { conditions.gotKeyboard(inFullScreen: false, at: start + 101) }

                // Assert
                XCTAssertTrue(conditions.wantsKeys, "\(losesKeyboardFirst) \(comesBackFirst)")
            }
        }
    }

    func testUnlockingDoesNotCaptureWhatWasNotOn() {
        // Arrange
        var released = conditions { $0.takeKeysBack() }
        var left = conditions()

        // Act
        released.lockedScreen(at: start)
        released.unlockedScreen(at: start + 10)
        released.gotKeyboard(inFullScreen: false, at: start + 10)
        left.lostKeyboard(at: start)
        left.lockedScreen(at: start + 60)
        left.unlockedScreen(at: start + 70)
        left.gotKeyboard(inFullScreen: false, at: start + 70)

        // Assert
        XCTAssertFalse(released.wantsKeys)
        XCTAssertFalse(left.wantsKeys)
    }

    func testAReturnLongAfterUnlockingNeedsAClick() {
        var conditions = conditions()
        conditions.lockedScreen(at: start)
        conditions.isAppActive = false
        conditions.unlockedScreen(at: start + 10)

        conditions.lostKeyboard(at: start + 10)
        conditions.gotKeyboard(inFullScreen: false, at: start + 60)

        XCTAssertFalse(conditions.wantsKeys)
    }

    func testFocusLostBehindTheLockScreenDoesNotComeBackLater() {
        // Arrange
        var conditions = conditions()

        // Act
        conditions.lockedScreen(at: start)
        conditions.lostKeyboard(at: start)
        conditions.isWindowKey = false
        conditions.isAppActive = false
        conditions.unlockedScreen(at: start + 10)
        conditions.gotKeyboard(inFullScreen: false, at: start + 70)

        // Assert
        XCTAssertFalse(conditions.wantsKeys)
    }

    func testKeysThatCameBackBehindTheLockScreenAndWentAgainStillResume() {
        var conditions = conditions()
        conditions.lockedScreen(at: start)
        conditions.gotKeyboard(inFullScreen: false, at: start + 5)
        conditions.lostKeyboard(at: start + 6)

        conditions.unlockedScreen(at: start + 10)

        XCTAssertTrue(conditions.wantsKeys)
    }

    func testLockingRightAfterAReturnWithoutAClickKeepsTheKeysLocal() {
        let returns: [(inout CaptureConditions) -> Void] = [
            { $0.takeKeysBack() }, { [start] in $0.gotKeyboard(inFullScreen: false, at: start + 0.5) }
        ]
        for (index, comeBack) in returns.enumerated() {
            // Arrange
            var conditions = conditions()
            conditions.lostKeyboard(at: start)
            comeBack(&conditions)

            // Act
            conditions.lockedScreen(at: start + 1)
            conditions.unlockedScreen(at: start + 10)
            conditions.gotKeyboard(inFullScreen: false, at: start + 10)

            // Assert
            XCTAssertFalse(conditions.wantsKeys, "return \(index)")
        }
    }

    func testGivingTheKeysTriesAFailedTapAgain() {
        var conditions = conditions { $0.hasTapFailed = true }

        conditions.giveKeys()

        XCTAssertEqual(CaptureState(conditions), .captured)
    }
}
