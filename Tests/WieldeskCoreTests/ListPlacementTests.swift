import WieldeskCore
import XCTest

final class ListPlacementTests: XCTestCase {
    private let list = CGRect(x: 100, y: 100, width: 500, height: 300)

    private func display(_ x: CGFloat, isCovered: Bool, height: CGFloat = 1080) -> ListPlacement.Display {
        let frame = CGRect(x: x, y: 0, width: 1920, height: height)
        return .init(frame: frame, usable: frame.insetBy(dx: 0, dy: 20), isCovered: isCovered)
    }

    private func newFrame(_ displays: ListPlacement.Display..., pointer: CGPoint = .zero) -> CGRect? {
        ListPlacement.newFrame(list: list, displays: displays, pointer: pointer)
    }

    func testStaysWhereItCanBeSeen() {
        XCTAssertNil(newFrame(display(0, isCovered: false), display(1920, isCovered: true)))
    }

    func testStaysIfEveryDisplayIsCovered() {
        XCTAssertNil(newFrame(display(0, isCovered: true)))
        XCTAssertNil(newFrame(display(0, isCovered: true), display(1920, isCovered: true)))
    }

    func testMovesToTheMiddleOfAFreeDisplay() {
        XCTAssertEqual(
            newFrame(display(0, isCovered: true), display(1920, isCovered: false)),
            CGRect(x: 1920 + 710, y: 390, width: 500, height: 300)
        )
    }

    func testPrefersTheDisplayWithThePointer() {
        let frame = newFrame(
            display(0, isCovered: true), display(1920, isCovered: false), display(3840, isCovered: false),
            pointer: CGPoint(x: 4000, y: 5)
        )

        XCTAssertEqual(frame?.minX, 3840 + 710)
    }

    func testFitsASmallDisplay() {
        XCTAssertEqual(newFrame(display(0, isCovered: true), display(1920, isCovered: false, height: 240))?.height, 200)
    }

    func testComesBackFromADisplayThatIsGone() {
        XCTAssertEqual(newFrame(display(5000, isCovered: false))?.minX, 5710)
    }
}
