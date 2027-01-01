import WieldeskCore
import XCTest

final class DockPolicyTests: XCTestCase {
    private func hidesDock(_ state: CaptureState, _ fullScreen: FullScreenState = .init(), isAutoHiding: Bool = true) -> Bool {
        DockPolicy.hidesDock(state, fullScreen: fullScreen, isAutoHiding: isAutoHiding)
    }

    func testHidesTheDockOnlyWhileEveryKeyIsCaptured() {
        XCTAssertTrue(hidesDock(.captured))
        for state: CaptureState in [
            .inactive, .releasedByUser, .limited(.needsPermission), .limited(.secureInput), .limited(.tapFailed)
        ] {
            XCTAssertFalse(hidesDock(state), "\(state)")
        }
    }

    func testLeavesADockAloneThatIsAlwaysThere() {
        XCTAssertFalse(hidesDock(.captured, isAutoHiding: false))
    }

    func testLeavesFullScreenToMacOSFromTheRequestToTheEnd() {
        // Arrange
        var fullScreen = FullScreenState()
        var results: [Bool] = []

        // Act
        fullScreen.toggle()
        results.append(hidesDock(.captured, fullScreen))
        for phase in [FullScreenState.Phase.entering, .fullScreen, .leaving, .window] {
            fullScreen.move(to: phase)
            results.append(hidesDock(.captured, fullScreen))
        }

        // Assert
        XCTAssertEqual(results, [false, false, false, false, true])
    }
}
