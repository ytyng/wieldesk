import WieldeskCore
import XCTest

final class SessionStatusTests: XCTestCase {
    private func available(_ status: SessionStatus?) -> [SessionAction] { SessionChoices(status).available }

    func testOffersOnlyWhatMakesSense() {
        XCTAssertEqual(available(nil), [.connect])
        XCTAssertEqual(available(.init(phase: .connecting)), [.showWindow, .disconnect])
        XCTAssertEqual(available(.init(phase: .connected)), [.showWindow, .enterFullScreen, .disconnect])
        XCTAssertEqual(available(.init(phase: .connected, isFullScreen: true)), [.showWindow, .leaveFullScreen, .disconnect])
        for phase in [SessionStatus.Phase.disconnected, .failed] {
            XCTAssertEqual(available(.init(phase: phase)), [.showWindow, .reconnect, .closeWindow])
        }
    }

    func testAnOpenQuestionStopsWhatNeedsTheWindow() {
        XCTAssertEqual(available(.init(phase: .connecting, hasSheet: true)), [.showWindow, .disconnect])
        XCTAssertEqual(available(.init(phase: .connected, hasSheet: true)), [.showWindow, .disconnect])
        XCTAssertEqual(available(.init(phase: .failed, hasSheet: true)), [.showWindow, .closeWindow])
    }

    func testTheWayOutOfFullScreenIsAlwaysOpen() {
        for phase in [SessionStatus.Phase.connecting, .connected] {
            for hasSheet in [true, false] {
                let status = SessionStatus(phase: phase, isFullScreen: true, hasSheet: hasSheet)
                XCTAssertTrue(available(status).contains(.leaveFullScreen), "\(status)")
            }
        }
    }

    func testNamesTheState() {
        let labels = [
            nil, SessionStatus(phase: .connecting), .init(phase: .connected), .init(phase: .connected, isFullScreen: true),
            .init(phase: .disconnected), .init(phase: .failed)
        ].map(SessionStatus.label)

        XCTAssertEqual(labels, ["Not connected", "Connecting…", "Connected", "Full screen", "Disconnected", "Failed"])
    }
}
