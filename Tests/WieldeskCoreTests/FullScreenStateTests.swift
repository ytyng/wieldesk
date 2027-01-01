import WieldeskCore
import XCTest

final class FullScreenStateTests: XCTestCase {
    private func state(_ phases: FullScreenState.Phase...) -> FullScreenState {
        var state = FullScreenState()
        phases.forEach { state.move(to: $0) }
        return state
    }

    func testLeavesAtOnceInFullScreen() {
        var state = state(.entering, .fullScreen)

        state.leave()

        XCTAssertTrue(state.hasToLeaveNow)
    }

    func testARequestWhileEnteringWaitsForTheEnd() {
        // Arrange
        var state = state(.entering)

        // Act
        state.leave()
        let isToggledDuringTheAnimation = state.hasToLeaveNow
        state.move(to: .fullScreen)

        // Assert
        XCTAssertFalse(isToggledDuringTheAnimation)
        XCTAssertTrue(state.hasToLeaveNow)
        XCTAssertFalse(state.isSettled)
    }

    func testARequestWhileLeavingDoesNotComeBackToFullScreen() {
        // Arrange
        var state = state(.entering, .fullScreen)
        state.leave()
        state.move(to: .leaving)

        // Act
        state.leave()
        let isToggledDuringTheAnimation = state.hasToLeaveNow
        state.move(to: .window)

        // Assert
        XCTAssertFalse(isToggledDuringTheAnimation)
        XCTAssertFalse(state.hasToLeaveNow)
        XCTAssertTrue(state.isSettled)
    }

    func testANormalWindowIsNeverToggled() {
        var state = FullScreenState()

        state.leave()
        state.move(to: .entering)
        state.move(to: .fullScreen)

        XCTAssertFalse(state.hasToLeaveNow)
    }

    func testAfterAFailureTheUserCanAskAgain() {
        // Arrange
        var state = state(.entering, .fullScreen)
        state.leave()
        state.move(to: .leaving)

        // Act
        state.move(to: .fullScreen)
        let isSettledAfterTheFailure = state.isSettled
        state.leave()

        // Assert
        XCTAssertTrue(isSettledAfterTheFailure)
        XCTAssertTrue(state.hasToLeaveNow)
    }
}
