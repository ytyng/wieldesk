@testable import WieldeskVNC
import XCTest

final class SentTextsTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 0)

    private func sent(_ texts: String...) -> SentTexts {
        var sent = SentTexts()
        texts.forEach { sent.add($0, at: start) }
        return sent
    }

    func testAnEchoCountsOnlyOnce() {
        var sent = sent("A")

        XCTAssertTrue(sent.takeEcho("A", at: start))
        XCTAssertFalse(sent.takeEcho("A", at: start))
    }

    func testALateEchoIsKnownAfterAnotherTextWasSent() {
        var sent = sent("A", "B")

        XCTAssertTrue(sent.takeEcho("A", at: start))
        XCTAssertTrue(sent.takeEcho("B", at: start))
    }

    func testATextTheMacMissedIsNotExpectedAnyMore() {
        var sent = sent("A", "B")

        XCTAssertTrue(sent.takeEcho("B", at: start))
        XCTAssertFalse(sent.takeEcho("A", at: start))
    }

    func testNewsInBetweenDoesNotHideAnEcho() {
        var sent = sent("A")

        XCTAssertFalse(sent.takeEcho("news", at: start))
        XCTAssertTrue(sent.takeEcho("A", at: start))
    }

    func testAnEchoThatNeverCameIsForgotten() {
        var sent = sent("A")

        XCTAssertFalse(sent.takeEcho("A", at: start.addingTimeInterval(SentTexts.patience + 1)))
    }
}
