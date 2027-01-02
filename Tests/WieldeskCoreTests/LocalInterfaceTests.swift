import WieldeskCore
import XCTest

final class LocalInterfaceTests: XCTestCase {
    private let otherStates: [CaptureState] = [
        .inactive, .released, .limited(.needsPermission), .limited(.secureInput), .limited(.tapFailed)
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

    func testNothingChangesWhileAnotherAppIsActive() {
        XCTAssertEqual(LocalInterface.momentToChange(isAppActive: false, hasKeyWindow: false), .whenActive)
        XCTAssertEqual(LocalInterface.momentToChange(isAppActive: false, hasKeyWindow: true), .whenActive)
        XCTAssertEqual(LocalInterface.momentToChange(isAppActive: true, hasKeyWindow: false), .later)
        XCTAssertEqual(LocalInterface.momentToChange(isAppActive: true, hasKeyWindow: true), .now)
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
