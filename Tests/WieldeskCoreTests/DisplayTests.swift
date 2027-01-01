import XCTest
@testable import WieldeskCore

final class DisplayTests: XCTestCase {
    func testTheScreenIsCentredAndKeepsItsShape() {
        let geometry = DisplayGeometry(screen: CGSize(width: 2000, height: 1000), view: CGSize(width: 1000, height: 800), backingScale: 1)

        XCTAssertEqual(geometry.scale, 0.5)
        XCTAssertEqual(geometry.contentRect, CGRect(x: 0, y: 150, width: 1000, height: 500))
    }

    func testPointsBecomeRemotePixels() {
        // Arrange: a Retina remote of 2880 x 1800 pixels in a view of 1440 x 900 points.
        let geometry = DisplayGeometry(screen: CGSize(width: 2880, height: 1800), view: CGSize(width: 1440, height: 900), backingScale: 2)

        // Assert
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 0, y: 0)), RemotePoint(x: 0, y: 0))
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 720.5, y: 450)), RemotePoint(x: 1441, y: 900))
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 1440, y: 900)), RemotePoint(x: 2879, y: 1799))
    }

    func testPointsOutsideGiveTheNearestEdge() {
        let geometry = DisplayGeometry(screen: CGSize(width: 2000, height: 1000), view: CGSize(width: 1000, height: 800), backingScale: 1)

        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: -50, y: 10)), RemotePoint(x: 0, y: 0))
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 5000, y: 5000)), RemotePoint(x: 1999, y: 999))
    }

    func testAnEmptyViewOrScreenHasNoPoints() {
        XCTAssertNil(DisplayGeometry(screen: .zero, view: CGSize(width: 10, height: 10), backingScale: 1).remotePoint(at: .zero))
        XCTAssertNil(DisplayGeometry(screen: CGSize(width: 10, height: 10), view: .zero, backingScale: 1).remotePoint(at: .zero))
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

    private func geometry(_ screen: (Int, Int), pixels view: (Int, Int), backingScale: CGFloat) -> DisplayGeometry {
        DisplayGeometry(
            screen: CGSize(width: screen.0, height: screen.1),
            view: CGSize(width: CGFloat(view.0) / backingScale, height: CGFloat(view.1) / backingScale),
            backingScale: backingScale
        )
    }

    func testAViewWithTheSamePixelsIsPixelForPixel() {
        for backingScale in [1.0, 2.0] as [CGFloat] {
            for size in [(1920, 1080), (1366, 768), (1365, 767), (3, 1)] {
                // Act
                let geometry = geometry(size, pixels: size, backingScale: backingScale)

                // Assert
                XCTAssertTrue(geometry.isPixelForPixel, "\(size) at \(backingScale)")
                XCTAssertEqual(geometry.scale, 1 / backingScale)
                XCTAssertEqual(geometry.contentRect, CGRect(origin: .zero, size: geometry.view))
            }
        }
    }

    func testEveryPixelIsUnderItsOwnPoint() {
        for backingScale in [1.0, 2.0] as [CGFloat] {
            let size = (1365, 767)
            let geometry = geometry(size, pixels: size, backingScale: backingScale)
            for pixel in 0..<size.0 {
                let start = CGFloat(pixel) / backingScale
                let end = (CGFloat(pixel + 1) / backingScale).nextDown
                XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: start, y: 0))?.x, pixel)
                XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: end, y: 0))?.x, pixel)
            }
            XCTAssertEqual(
                geometry.remotePoint(at: CGPoint(x: geometry.view.width, y: geometry.view.height)),
                RemotePoint(x: size.0 - 1, y: size.1 - 1)
            )
        }
    }

    func testOnePixelLessOrMoreIsScaled() {
        let smaller = geometry((1920, 1080), pixels: (1920, 1079), backingScale: 1)
        let larger = geometry((1920, 1080), pixels: (1921, 1081), backingScale: 1)

        XCTAssertFalse(smaller.isPixelForPixel)
        XCTAssertEqual(smaller.contentRect.height, 1079)
        XCTAssertFalse(larger.isPixelForPixel)
        XCTAssertEqual(larger.contentRect.width, 1921, accuracy: 0.001)
    }

    func testRoomInOneDirectionKeepsThePixelsWhole() {
        // Arrange: the same width, and an odd number of spare rows.
        let geometry = geometry((1920, 1080), pixels: (1920, 1201), backingScale: 2)

        // Assert
        XCTAssertTrue(geometry.isPixelForPixel)
        XCTAssertEqual(geometry.contentRect, CGRect(x: 0, y: 30, width: 960, height: 540))
        XCTAssertEqual(geometry.remotePoint(at: CGPoint(x: 0, y: 30)), RemotePoint(x: 0, y: 0))
    }

    func testTheSideThatFitsBeginsExactlyAtTheEdge() {
        // Arrange: sizes whose rounding errors do not cancel out.
        let wide = geometry((1680, 1050), pixels: (3456, 2234), backingScale: 2)
        let high = geometry((1280, 800), pixels: (3024, 1890), backingScale: 2)

        // Assert
        XCTAssertEqual(wide.contentRect.minX, 0)
        XCTAssertEqual(high.contentRect.minY, 0)
    }

    func testTheFirstWindowIsPixelForPixelWithOddSides() {
        // Arrange
        let screen = CGSize(width: 1365, height: 767)

        // Act
        let size = DisplayGeometry.initialSize(
            screen: screen, available: CGSize(width: 1400, height: 900), backingScale: 2
        )
        let geometry = DisplayGeometry(screen: screen, view: size, backingScale: 2)

        // Assert
        XCTAssertEqual(size, CGSize(width: 683, height: 384))
        XCTAssertTrue(geometry.isPixelForPixel)
        XCTAssertEqual(geometry.contentRect, CGRect(x: 0, y: 0, width: 682.5, height: 383.5))
    }

    func testOnlyAWindowBehindTheCameraHousingIsInset() {
        XCTAssertEqual(DisplayGeometry.topInset(windowTop: 1117, displayTop: 1117, housing: 32), 32)
        XCTAssertEqual(DisplayGeometry.topInset(windowTop: 1085, displayTop: 1117, housing: 32), 0)
        XCTAssertEqual(DisplayGeometry.topInset(windowTop: 1080, displayTop: 1080, housing: 0), 0)
    }

    func testThePermissionHasItsNameInThisVersionOfMacOS() {
        func name(_ major: Int, _ minor: Int) -> String {
            CapturePermission(macOS: .init(majorVersion: major, minorVersion: minor, patchVersion: 0)).name
        }

        XCTAssertEqual([name(14, 6), name(27, 2)], ["Accessibility", "Accessibility"])
        XCTAssertEqual(Set([name(27, 3), name(28, 0)]), ["System & App Protection Override"])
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
