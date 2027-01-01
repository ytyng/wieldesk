import XCTest
@testable import WieldeskCore

final class DisplayTests: XCTestCase {
    func testTheScreenIsCentredAndKeepsItsShape() {
        let geometry = DisplayGeometry(screen: CGSize(width: 2000, height: 1000), view: CGSize(width: 1000, height: 800))

        XCTAssertEqual(geometry.scale, 0.5)
        XCTAssertEqual(geometry.contentRect, CGRect(x: 0, y: 150, width: 1000, height: 500))
    }

    func testPointsBecomeRemotePixels() {
        // Arrange: a Retina remote of 2880 x 1800 pixels in a view of 1440 x 900 points.
        let geometry = DisplayGeometry(screen: CGSize(width: 2880, height: 1800), view: CGSize(width: 1440, height: 900))

        // Assert
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 0, y: 0)), RemotePoint(x: 0, y: 0))
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 720.5, y: 450)), RemotePoint(x: 1441, y: 900))
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 1440, y: 900)), RemotePoint(x: 2879, y: 1799))
    }

    func testPointsOutsideGiveTheNearestEdge() {
        let geometry = DisplayGeometry(screen: CGSize(width: 2000, height: 1000), view: CGSize(width: 1000, height: 800))

        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: -50, y: 10)), RemotePoint(x: 0, y: 0))
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 5000, y: 5000)), RemotePoint(x: 1999, y: 999))
    }

    func testAnEmptyViewOrScreenHasNoPoints() {
        XCTAssertNil(DisplayGeometry(screen: .zero, view: CGSize(width: 10, height: 10)).remotePoint(at: .zero))
        XCTAssertNil(DisplayGeometry(screen: CGSize(width: 10, height: 10), view: .zero).remotePoint(at: .zero))
    }

    func testTheFirstWindowSizeIsPixelForPixelIfItFits() {
        let screen = CGSize(width: 1600, height: 1000)

        XCTAssertEqual(
            DisplayGeometry.initialSize(screen: screen, available: CGSize(width: 1400, height: 900), backingScale: 2),
            CGSize(width: 800, height: 500)
        )
        XCTAssertEqual(
            DisplayGeometry.initialSize(screen: screen, available: CGSize(width: 800, height: 900), backingScale: 1),
            CGSize(width: 800, height: 500)
        )
    }

    func testTrackpadDistancesAddUpToSteps() {
        // Arrange
        var scroll = ScrollAccumulator()

        // Act
        let steps = (0..<5).map { _ in scroll.add(x: 0, y: 4, isPrecise: true).y }

        // Assert
        XCTAssertEqual(steps, [0, 0, 1, 0, 1])
    }

    func testTurningAroundDropsTheRest() {
        var scroll = ScrollAccumulator()
        _ = scroll.add(x: 0, y: 9, isPrecise: true)

        XCTAssertEqual(scroll.add(x: 0, y: -10, isPrecise: true).y, -1)
    }

    func testAWheelNotchIsAtLeastOneStepAndAFlickIsLimited() {
        var scroll = ScrollAccumulator()

        XCTAssertEqual(scroll.add(x: 0, y: 0.1, isPrecise: false).y, 1)
        XCTAssertEqual(scroll.add(x: -0.1, y: 0, isPrecise: false).x, -1)
        XCTAssertEqual(scroll.add(x: 0, y: -5000, isPrecise: true).y, -20)
        XCTAssertEqual(scroll.add(x: 0, y: 0, isPrecise: false).y, 0)
    }
}
