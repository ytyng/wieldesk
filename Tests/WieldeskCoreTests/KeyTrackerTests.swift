import XCTest
@testable import WieldeskCore

final class KeyTrackerTests: XCTestCase {
    private let leftCommand = ModifierBits.command | 0x08
    private let rightCommand = ModifierBits.command | 0x10
    private let leftShift = ModifierBits.shift | 0x02
    private let c = RemoteKey(keyCode: 8, text: "c")
    private var tracker = KeyTracker(releaseShortcut: .defaultRelease)

    override func setUp() {
        tracker = KeyTracker(releaseShortcut: .defaultRelease)
    }

    private func down(_ keyCode: UInt16) -> RemoteKeyEvent {
        RemoteKeyEvent(key: RemoteKey(keyCode: keyCode), isDown: true)
    }

    private func up(_ keyCode: UInt16) -> RemoteKeyEvent {
        RemoteKeyEvent(key: RemoteKey(keyCode: keyCode), isDown: false)
    }

    func testCommandCGoesToTheRemoteOnly() {
        // Act
        let outcomes = [
            tracker.handle(.modifier(keyCode: 55), flags: leftCommand),
            tracker.handle(.down(c, isRepeat: false), flags: leftCommand),
            tracker.handle(.up(keyCode: 8), flags: leftCommand),
            tracker.handle(.modifier(keyCode: 55), flags: 0)
        ]

        // Assert
        XCTAssertTrue(outcomes.allSatisfy(\.isSwallowed))
        XCTAssertEqual(outcomes.flatMap(\.remote), [
            down(55), RemoteKeyEvent(key: c, isDown: true), RemoteKeyEvent(key: c, isDown: false), up(55)
        ])
        XCTAssertEqual(tracker.heldKeyCodes, [])
    }

    func testBothCommandKeysAreFollowedSeparately() {
        _ = tracker.handle(.modifier(keyCode: 55), flags: leftCommand)
        _ = tracker.handle(.modifier(keyCode: 54), flags: leftCommand | rightCommand)

        let outcome = tracker.handle(.modifier(keyCode: 55), flags: rightCommand)

        XCTAssertEqual(outcome.remote, [up(55)])
        XCTAssertEqual(tracker.heldKeyCodes, [54])
    }

    func testTheUpNamesTheKeyAsItWasSent() {
        // Arrange: Shift goes up between the key's down and up.
        let capital = RemoteKey(keyCode: 8, text: "C")
        _ = tracker.handle(.modifier(keyCode: 56), flags: leftShift)
        _ = tracker.handle(.down(capital, isRepeat: false), flags: leftShift)
        _ = tracker.handle(.modifier(keyCode: 56), flags: 0)

        // Act
        let outcome = tracker.handle(.up(keyCode: 8), flags: 0)

        // Assert
        XCTAssertEqual(outcome.remote, [RemoteKeyEvent(key: capital, isDown: false)])
    }

    func testReleaseAllSendsAnUpForEveryHeldKey() {
        _ = tracker.handle(.modifier(keyCode: 55), flags: leftCommand)
        _ = tracker.handle(.down(c, isRepeat: false), flags: leftCommand)

        XCTAssertEqual(tracker.releaseAll(), [RemoteKeyEvent(key: c, isDown: false), up(55)])
        XCTAssertEqual(tracker.releaseAll(), [])
    }

    func testTheReleaseShortcutIsNotSentAndLeavesNothingHeld() {
        // Arrange
        let flags = ModifierBits.control | 0x01 | ModifierBits.option | 0x20 | leftCommand
        _ = tracker.handle(.modifier(keyCode: 59), flags: ModifierBits.control | 0x01)
        _ = tracker.handle(.modifier(keyCode: 58), flags: ModifierBits.control | 0x01 | ModifierBits.option | 0x20)
        _ = tracker.handle(.modifier(keyCode: 55), flags: flags)

        // Act
        let outcome = tracker.handle(.down(RemoteKey(keyCode: 53), isRepeat: false), flags: flags)

        // Assert
        XCTAssertTrue(outcome.isReleaseShortcut)
        XCTAssertTrue(outcome.isSwallowed)
        XCTAssertEqual(outcome.remote, [up(55), up(58), up(59)])
        XCTAssertEqual(tracker.heldKeyCodes, [])
    }

    func testAModifierHeldBeforeTheCaptureIsSentAndStillGoesUpLocally() {
        // Act: ⌘ was pressed for ⌘Tab, before Wieldesk had the keyboard.
        let pressed = tracker.handle(.down(c, isRepeat: false), flags: leftCommand)
        _ = tracker.handle(.up(keyCode: 8), flags: leftCommand)
        let released = tracker.handle(.modifier(keyCode: 55), flags: 0)

        // Assert
        XCTAssertEqual(pressed.remote, [down(55), RemoteKeyEvent(key: c, isDown: true)])
        XCTAssertEqual(released.remote, [up(55)])
        XCTAssertFalse(released.isSwallowed, "macOS would believe that ⌘ is still held")
    }

    func testUpsAndRepeatsOfKeysFromBeforeTheCaptureStayAway() {
        let repeated = tracker.handle(.down(c, isRepeat: true), flags: 0)
        let released = tracker.handle(.up(keyCode: 8), flags: 0)
        let modifier = tracker.handle(.modifier(keyCode: 55), flags: 0)

        XCTAssertEqual(repeated, KeyTracker.Outcome(isSwallowed: true))
        XCTAssertEqual(released, KeyTracker.Outcome(isSwallowed: false))
        XCTAssertEqual(modifier, KeyTracker.Outcome(isSwallowed: false))
    }

    func testRepeatsOfAHeldKeyAreSent() {
        _ = tracker.handle(.down(c, isRepeat: false), flags: 0)

        let outcome = tracker.handle(.down(c, isRepeat: true), flags: 0)

        XCTAssertEqual(outcome.remote, [RemoteKeyEvent(key: c, isDown: true)])
        XCTAssertEqual(tracker.heldKeyCodes, [8])
    }

    func testAModifierWithoutAKeyBehindItDoesNotStick() {
        // Act: an event made by another app has ⌘ in its flags, without a side.
        let pressed = tracker.handle(.down(c, isRepeat: false), flags: ModifierBits.command)
        let released = tracker.handle(.up(keyCode: 8), flags: ModifierBits.command)

        // Assert
        XCTAssertEqual(pressed.remote, [down(55), RemoteKeyEvent(key: c, isDown: true)])
        XCTAssertEqual(released.remote, [RemoteKeyEvent(key: c, isDown: false), up(55)])
        XCTAssertEqual(tracker.heldKeyCodes, [])
    }

    func testAMissedModifierUpIsMadeUpForByTheNextKey() {
        _ = tracker.handle(.modifier(keyCode: 55), flags: leftCommand)

        let outcome = tracker.handle(.down(c, isRepeat: false), flags: 0)

        XCTAssertEqual(outcome.remote, [up(55), RemoteKeyEvent(key: c, isDown: true)])
    }

    func testKeysThroughTheWindowGoUpAtOnceWhileCommandIsHeld() {
        let outcome = tracker.handle(.down(c, isRepeat: false), flags: leftCommand, sendsUpAtOnce: true)

        XCTAssertEqual(outcome.remote, [
            down(55), RemoteKeyEvent(key: c, isDown: true), RemoteKeyEvent(key: c, isDown: false)
        ])
        XCTAssertEqual(tracker.heldKeyCodes, [55])
    }

    func testCapsLockIsOnePressPerEvent() {
        for flags in [ModifierBits.capsLock, 0] {
            XCTAssertEqual(
                tracker.handle(.modifier(keyCode: 57), flags: flags),
                KeyTracker.Outcome(isSwallowed: true, remote: [down(57), up(57)])
            )
        }
    }

    func testMediaKeysAreSwallowedButPowerIsNot() {
        XCTAssertTrue(MediaKey.isSwallowed(subtype: 8, data1: 0 << 16 | 0xA00)) // volume up
        XCTAssertTrue(MediaKey.isSwallowed(subtype: 8, data1: 16 << 16 | 0xA00)) // play
        XCTAssertFalse(MediaKey.isSwallowed(subtype: 8, data1: 6 << 16 | 0xA00)) // power
        XCTAssertFalse(MediaKey.isSwallowed(subtype: 7, data1: 0)) // a mouse button
    }
}
