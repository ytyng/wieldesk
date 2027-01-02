import WieldeskCore
import XCTest

final class FullScreenStateTests: XCTestCase {
    private func covering() -> FullScreenState {
        var state = FullScreenState()
        _ = state.enter(hasSheet: false)
        return state
    }

    func testEntersAndLeaves() {
        var state = FullScreenState()

        XCTAssertTrue(state.enter(hasSheet: false))
        XCTAssertTrue(state.isOn)
        XCTAssertFalse(state.enter(hasSheet: false), "it is there already")
        XCTAssertEqual(state.leave(hasSheet: false), .now)
        XCTAssertFalse(state.isOn)
    }

    func testLeavingANormalWindowDoesNothing() {
        var state = FullScreenState()

        XCTAssertEqual(state.leave(hasSheet: false), .none)
        XCTAssertEqual(state.leave(hasSheet: true), .none)
        XCTAssertEqual(state.sheetEnded(hasScreen: true), .none)
    }

    func testDoesNotEnterUnderASheet() {
        var state = FullScreenState()

        XCTAssertFalse(state.enter(hasSheet: true))
        XCTAssertFalse(state.isOn)
    }

    func testLeavesOnceTheSheetIsGoneAndKeepsTheKeysReleasedUntilThen() {
        // Arrange
        var state = covering()

        // Act
        let first = state.leave(hasSheet: true)
        let takesKeysMeanwhile = state.takesKeysAgain
        let next = state.sheetEnded(hasScreen: true)
        let last = state.leave(hasSheet: false)

        // Assert
        XCTAssertEqual(first, .afterSheet)
        XCTAssertFalse(takesKeysMeanwhile)
        XCTAssertEqual(next, .leave)
        XCTAssertEqual(last, .now)
        XCTAssertTrue(state.takesKeysAgain)
    }

    func testASheetThatJustEndsDoesNotLeave() {
        XCTAssertEqual(covering().sheetEnded(hasScreen: true), .none)
    }

    func testStartsWithTheFirstScreenOnlyOnce() {
        // Arrange
        var state = FullScreenState(startsWithFirstScreen: true)

        // Act
        let startsWithoutScreen = state.startsNow(hasScreen: false, hasSheet: false)
        let startsUnderSheet = state.startsNow(hasScreen: true, hasSheet: true)
        let afterSheet = state.sheetEnded(hasScreen: true)
        _ = state.enter(hasSheet: false)
        _ = state.leave(hasSheet: false)

        // Assert
        XCTAssertFalse(startsWithoutScreen)
        XCTAssertFalse(startsUnderSheet)
        XCTAssertEqual(afterSheet, .enter)
        XCTAssertFalse(state.startsNow(hasScreen: true, hasSheet: false))
    }

    func testTheShortcutCancelsAStartThatIsStillToCome() {
        // Arrange
        var state = FullScreenState(startsWithFirstScreen: true)
        let tookShortcut = state.takesShortcut

        // Act
        state.cancelStart()

        // Assert
        XCTAssertTrue(tookShortcut)
        XCTAssertFalse(state.takesShortcut)
        XCTAssertFalse(state.startsNow(hasScreen: true, hasSheet: false))
    }

    func testAnEndOfTheSessionBeforeTheFirstScreenKeepsTheWish() {
        var state = FullScreenState(startsWithFirstScreen: true)

        XCTAssertEqual(state.leave(hasSheet: false), .none)

        XCTAssertTrue(state.startsNow(hasScreen: true, hasSheet: false))
    }

    func testFullScreenThatIsAskedForLaterStartsWithTheScreen() {
        // Arrange
        var waiting = FullScreenState(), covering = covering()

        // Act
        waiting.startLater()
        covering.startLater()
        _ = covering.leave(hasSheet: false)

        // Assert
        XCTAssertFalse(waiting.startsNow(hasScreen: false, hasSheet: false))
        XCTAssertTrue(waiting.startsNow(hasScreen: true, hasSheet: false))
        XCTAssertFalse(covering.startsNow(hasScreen: true, hasSheet: false), "it was there already")
    }
}
