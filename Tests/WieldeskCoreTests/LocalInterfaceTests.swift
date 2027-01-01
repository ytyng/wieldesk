import WieldeskCore
import XCTest

final class LocalInterfaceTests: XCTestCase {
    private let otherStates: [CaptureState] = [
        .inactive, .releasedByUser, .limited(.needsPermission), .limited(.secureInput), .limited(.tapFailed)
    ]

    private func hidden(_ state: CaptureState, coversDisplay: Bool = false, isDockAutoHiding: Bool = true) -> LocalInterface {
        LocalInterface.hidden(state, coversDisplay: coversDisplay, isDockAutoHiding: isDockAutoHiding)
    }

    func testANormalWindowHidesOnlyTheDockAndOnlyWhileEveryKeyIsCaptured() {
        XCTAssertEqual(hidden(.captured), .dock)
        for state in otherStates {
            XCTAssertEqual(hidden(state), [], "\(state)")
        }
    }

    func testANormalWindowLeavesADockAloneThatIsAlwaysThere() {
        XCTAssertEqual(hidden(.captured, isDockAutoHiding: false), [])
    }

    func testFullScreenHidesEverythingWhoeverGetsTheKeys() {
        for state in otherStates + [.captured] {
            for isDockAutoHiding in [true, false] {
                XCTAssertEqual(
                    hidden(state, coversDisplay: true, isDockAutoHiding: isDockAutoHiding), [.dock, .menuBar], "\(state)"
                )
            }
        }
    }
}
