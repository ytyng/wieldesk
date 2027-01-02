import XCTest
@testable import WieldeskCore

/// A keyboard whose events go through `KeyTranslator`. What the remote
/// computer gets is written like "+left_control +c -c -left_control".
final class KeyTranslatorTests: XCTestCase {
    private var translator = KeyTranslator(releaseShortcut: .defaultRelease, map: KeyMap())
    private var flags: UInt = 0
    private var log: [String] = []
    private var remoteDown: [String] = []

    private func use(_ map: KeyMap) {
        translator = KeyTranslator(releaseShortcut: .defaultRelease, map: map)
        (flags, log, remoteDown) = (0, [], [])
    }

    private let shifted = ["1": "!"]

    private func useWindows(_ more: String...) {
        var map = KeyMap.preset("windows")!
        more.forEach { map.set(try! KeyMap.Entry($0)) }
        use(map)
    }

    private func name(_ key: RemoteKey) -> String {
        for family in KeyNames.modifiers {
            if family.left == key.keyCode { return "left_\(family.remoteName)" }
            if family.right == key.keyCode { return "right_\(family.remoteName)" }
        }
        return key.text ?? (KeyNames.positions + KeyNames.remoteOnly).first { $0.keyCode == key.keyCode }?.name ?? "?"
    }

    private func record(_ events: [RemoteKeyEvent]) {
        for event in events {
            let name = name(event.key)
            log.append((event.isDown ? "+" : "-") + name)
            remoteDown.removeAll { $0 == name }
            if event.isDown { remoteDown.append(name) }
        }
    }

    private func code(_ name: String) -> UInt16 {
        if let modifier = KeyNames.modifier(name) { return modifier.keyCode ?? modifier.family.left }
        return KeyNames.characters.first { $0.name == name }?.keyCode ?? KeyNames.positions.first { $0.name == name }!.keyCode
    }

    @discardableResult
    private func press(_ name: String, types text: String? = nil, plain: String? = nil, upAtOnce: Bool = false) -> KeyTracker.Outcome {
        let keyCode = code(name)
        let outcome: KeyTracker.Outcome
        if let modifier = ModifierKey.with(keyCode: keyCode) {
            flags |= modifier.bit | modifier.deviceBit
            outcome = translator.handle(.modifier(keyCode: keyCode), flags: flags)
        } else {
            let character = KeyNames.characters.first { $0.name == name }.map { String($0.character) }
            let isShifted = flags & ModifierBits.shift != 0
            let key = RemoteKey(
                keyCode: keyCode, text: text ?? (isShifted ? character?.uppercased() : character), plainText: plain ?? text ?? character,
                shiftedText: text ?? shifted[name] ?? character?.uppercased()
            )
            outcome = translator.handle(.down(key, isRepeat: false), flags: flags, sendsUpAtOnce: upAtOnce)
        }
        record(outcome.remote)
        return outcome
    }

    private func release(_ name: String) {
        let keyCode = code(name)
        if let modifier = ModifierKey.with(keyCode: keyCode) {
            flags &= ~modifier.deviceBit
            let family = ModifierKey.all.filter { $0.bit == modifier.bit }
            if !family.contains(where: { flags & $0.deviceBit != 0 }) { flags &= ~modifier.bit }
            record(translator.handle(.modifier(keyCode: keyCode), flags: flags).remote)
        } else {
            record(translator.handle(.up(keyCode: keyCode), flags: flags).remote)
        }
    }

    private func tap(_ name: String) {
        press(name)
        release(name)
    }

    private func point(_ action: RemotePointerEvent.Action) {
        record(translator.handle(action))
        switch action {
        case .down: log.append("click")
        case .scroll: log.append("scroll")
        default: break
        }
    }

    private func expect(_ text: String, _ note: String = "", line: UInt = #line) {
        XCTAssertEqual(log.joined(separator: " "), text, note, line: line)
        log = []
    }

    private func expectNothingHeld(line: UInt = #line) {
        XCTAssertEqual(remoteDown, [], line: line)
    }

    // MARK: Without a map

    func testWithoutAMapTheTrackersEventsAreUntouched() {
        // Arrange
        var tracker = KeyTracker(releaseShortcut: .defaultRelease)
        let a = RemoteKey(keyCode: 0, text: "A", plainText: "a")
        let events: [(KeyTracker.Event, UInt)] = [
            (.modifier(keyCode: 55), ModifierBits.command | 8), (.down(a, isRepeat: false), ModifierBits.command | 8),
            (.down(a, isRepeat: true), ModifierBits.command | 8), (.modifier(keyCode: 55), 0), (.up(keyCode: 0), 0),
            (.modifier(keyCode: 59), ModifierBits.control | 1), (.modifier(keyCode: 59), 0), (.modifier(keyCode: 57), 0)
        ]

        // Act and assert
        for (event, flags) in events {
            XCTAssertEqual(translator.handle(event, flags: flags), tracker.handle(event, flags: flags))
        }
        XCTAssertEqual(translator.handle(.down(.left)), [])
        XCTAssertEqual(translator.releaseAll(), tracker.releaseAll())
    }

    // MARK: Single keys and modifiers

    func testTheJapaneseKeys() {
        useWindows()

        tap("eisu")
        tap("kana")

        expect("+muhenkan -muhenkan +henkan_ultravnc -henkan_ultravnc")
    }

    func testTheJapaneseKeysAsTapsOfAlt() {
        useWindows("eisu=left_alt", "kana=right_alt")

        tap("eisu")
        tap("kana")

        expect("+left_alt -left_alt +right_alt -right_alt")
    }

    func testCommandHeldALittleTooLongForATap() {
        useWindows()

        tap("left_command")
        tap("eisu")

        expect("+left_control -left_control +muhenkan -muhenkan")
        expectNothingHeld()
    }

    func testCommandIsControl() {
        useWindows()

        press("left_command")
        expect("", "nothing until a key needs it")
        tap("c")
        tap("v")
        release("left_command")
        press("right_command")
        tap("c")
        release("right_command")

        expect("+left_control +c -c +v -v -left_control +right_control +c -c -right_control")
    }

    func testAModifierPressedAloneIsATap() {
        useWindows()

        press("control")
        expect("")
        release("control")

        expect("+left_windows -left_windows")
    }

    func testTwoKeysForOneAreUpWhenBothAreUp() {
        useWindows()

        press("left_control")
        press("left_option")
        tap("e")
        release("left_control")
        expect("+left_windows +e -e")
        tap("r")
        release("left_option")

        expect("+r -r -left_windows")
    }

    func testASideOfItsOwnGoesBeforeBothSides() throws {
        use(KeyMap([try KeyMap.Entry("option=windows"), try KeyMap.Entry("right_option=right_alt")]))

        for key in ["left_option", "right_option"] { tap(key) }

        expect("+left_windows -left_windows +right_alt -right_alt")
    }

    func testTheUpIsForWhatWentDown() {
        useWindows()

        press("left_command")
        press("c")
        release("left_command")
        release("c")

        expect("+left_control +c -left_control -c")
    }

    // MARK: Combinations

    func testControlAIsHomeAndNoTapOfWindows() {
        useWindows("control+a=home", "control+e=end")

        press("left_control")
        tap("a")
        tap("e")
        release("left_control")

        expect("+home -home +end -end")
        expectNothingHeld()
    }

    func testShiftGoesAlongWithACombination() {
        useWindows("control+a=home", "command+y=control+z")

        press("shift")
        press("control")
        tap("a")
        release("control")
        press("command")
        tap("y")
        release("command")
        release("shift")

        expect("+left_shift +home -home +left_control +Z -Z -left_control -left_shift")
    }

    func testWindowsGoesUpBeforeACombinationThatDoesNotWantIt() {
        useWindows("control+a=home")

        press("control")
        tap("r")
        press("a")
        release("control")
        release("a")

        expect("+left_windows +r -r -left_windows +home -home")
    }

    func testAnotherModifierMakesItAnotherCombination() {
        useWindows("control+a=home")

        press("control")
        press("command")
        tap("a")
        release("command")
        release("control")

        expect("+left_windows +left_control +a -a -left_control -left_windows")
    }

    func testACombinationIsFoundByTheLetterAndNotByThePosition() {
        useWindows("control+a=home")
        press("control")

        press("q", types: "a")
        release("q")
        press("a", types: "q")
        release("a")
        expect("+home -home +left_windows +q -q")
        // Cyrillic has no Latin letters, so there the position counts.
        press("a", types: "ф")
        release("a")
        release("control")

        expect("-left_windows +home -home")
    }

    func testTheModifiersOfATargetGoUpWithItsKey() {
        useWindows("command+left=alt+left", "f13=control+shift+escape")

        press("command")
        tap("left")
        expect("+left_alt +left -left -left_alt")
        release("command")
        tap("f13")

        expect("+left_control +left_shift +escape -escape -left_shift -left_control")
        expectNothingHeld()
    }

    // MARK: The list of windows

    func testCommandTabWalksThroughTheWindows() {
        useWindows()

        press("left_command")
        tap("tab")
        expect("+left_alt +tab -tab", "no Control, and Alt stays")
        tap("tab")
        press("shift")
        tap("tab")
        release("shift")
        expect("+tab -tab +left_shift +tab -tab -left_shift")
        release("left_command")

        expect("-left_alt")
        expectNothingHeld()
    }

    func testEscapeAndArrowsStayInTheList() {
        useWindows()

        press("command")
        tap("tab")
        tap("right")
        tap("escape")
        release("command")

        expect("+left_alt +tab -tab +right -right +escape -escape -left_alt")
    }

    func testAnotherKeyAfterCommandTabChoosesAndIsControlAgain() {
        useWindows()

        press("command")
        tap("tab")
        tap("c")
        release("command")

        expect("+left_alt +tab -tab -left_alt +left_control +c -c -left_control")
    }

    func testCommandTabAfterCommandC() {
        useWindows()

        press("command")
        tap("c")
        press("tab")
        release("command")
        release("tab")

        expect("+left_control +c -c -left_control +left_alt +tab -tab -left_alt")
    }

    func testAClickInTheListKeepsItOpen() {
        useWindows()

        press("command")
        tap("tab")
        point(.down(.left))
        point(.up(.left))
        release("command")

        expect("+left_alt +tab -tab click -left_alt")
    }

    // MARK: Mouse

    func testCommandClickAndScroll() {
        useWindows()

        press("command")
        point(.down(.left))
        point(.up(.left))
        point(.scroll(x: 0, y: 1))
        release("command")
        press("option")
        point(.scroll(x: 0, y: 1))
        release("option")

        expect("+left_control click scroll -left_control +left_windows scroll +left_control -left_control -left_windows")
    }

    func testAModifierDuringADragIsSentAtOnce() {
        useWindows()

        point(.down(.left))
        press("command")
        expect("click +left_control")
        point(.up(.left))
        release("command")

        expect("-left_control")
    }

    func testThePointerMovingSendsOnlyControl() {
        useWindows()

        press("control")
        point(.move)
        release("control")
        expect("+left_windows -left_windows")
        press("command")
        point(.move)
        expect("+left_control")
        release("command")

        expect("-left_control")
    }

    func testWindowsIsNeverAloneAfterAClick() {
        useWindows("control+a=home")

        press("control")
        point(.down(.left))
        point(.up(.left))
        tap("a")
        release("control")
        expect("+left_windows click +left_control -left_control -left_windows +home -home")
        point(.down(.left))
        press("control")
        tap("a")
        point(.up(.left))
        release("control")

        expect("click +left_windows +left_control -left_control -left_windows +home -home")
        expectNothingHeld()
    }

    func testAModifierPressedWhileAKeyRepeatsCounts() {
        useWindows("control+a=home")

        press("right")
        press("shift")
        press("right")
        release("right")
        release("shift")
        expect("+right +left_shift +right -right -left_shift")
        press("control")
        press("a")
        release("control")
        press("control")
        press("a")
        release("a")
        release("control")

        expect("+home +home -home")
    }

    func testAModifierThatComesAfterTheKeyIsNotPartOfItsCombination() {
        // Arrange
        useWindows("control+right=home")
        press("right")

        // Act
        press("control")
        press("right")
        release("right")
        release("control")

        // Assert
        expect("+right +left_windows +right -right -left_windows")
    }

    func testLettersFollowTheShiftOfTheRemoteComputer() {
        // Arrange
        use(KeyMap([try! KeyMap.Entry("command=shift"), try! KeyMap.Entry("shift=control")]))

        // Act
        press("command")
        press("a")
        release("a")
        press("1")
        release("1")
        release("command")

        // Assert
        expect("+left_shift +A -A +! -! -left_shift")

        // Act
        press("shift")
        press("a")
        release("a")
        release("shift")

        // Assert
        expect("+left_control +a -a -left_control")
    }

    func testAKeyAndAMappedOneForTheSameAreUpWhenBothAre() {
        // Arrange
        use(KeyMap(["f5=space", "f6=b"].map { try! KeyMap.Entry($0) }))

        // Act
        press("f5")
        press("space", types: " ")
        release("f5")

        // Assert
        expect("+space +space")
        release("space")
        expect("-space")

        // Act: a layout with another letter at the place of n
        press("f6")
        press("n", types: "b")
        release("f6")

        // Assert
        expect("+b +b")
        release("n")
        expect("-b")
    }

    func testAModifierThatTypesALetterFollowsTheShiftBeforeIt() {
        // Arrange
        use(KeyMap([try! KeyMap.Entry("command=a")]))

        // Act
        press("shift")
        press("command")
        release("command")
        release("shift")

        // Assert
        expect("+left_shift +A -A -left_shift")
    }

    func testTargetsAndOtherKeysThatHoldShiftCountToo() {
        // Arrange
        use(KeyMap(["f5=shift+1", "f6=shift", "f7=slash"].map { try! KeyMap.Entry($0) }))

        // Act
        for key in ["f5", "f6", "a", "f7"] { press(key) }
        for key in ["f7", "a", "f6", "f5"] { release(key) }

        // Assert
        expect("+left_shift +! +left_shift +A +? -? -A -! -left_shift")

        // Act
        press("f5")
        release("f5")

        // Assert
        expect("+left_shift +! -! -left_shift")
    }

    func testBothCommandKeysHoldTheListOfWindows() {
        useWindows()

        press("left_command")
        press("right_command")
        tap("tab")
        release("left_command")
        expect("+left_alt +tab -tab")
        release("right_command")

        expect("-left_alt")
    }

    // MARK: Leaving

    func testTheReleaseShortcutWorksWithAnyMapAndSendsNothing() {
        useWindows("escape=a", "control+option+command+escape=b")

        press("control")
        press("option")
        press("command")
        let outcome = press("escape")

        XCTAssertTrue(outcome.isReleaseShortcut)
        expect("")
    }

    func testReleaseAllLetsGoOfWhatIsDownAndNotOfWhatWaits() {
        useWindows()
        press("command")
        press("tab")
        press("shift")
        expect("+left_alt +tab")

        record(translator.releaseAll())

        expect("-tab -left_alt")
        record(translator.releaseAll())
        expect("")
    }

    func testAMapChangedWhileKeysAreHeldLeavesNothingDown() throws {
        // Arrange
        useWindows()
        press("command")
        press("c")
        expect("+left_control +c")

        // Act
        record(translator.change(to: KeyMap([try KeyMap.Entry("command=alt")])))

        // Assert
        expect("-c -left_control")
        release("c")
        expect("")
        tap("f4")
        release("command")
        expect("+left_alt +f4 -f4 -left_alt")
        record(translator.change(to: KeyMap()))
        tap("command")
        expect("+left_windows -left_windows")
    }

    func testKeysWithoutUpsThroughTheWindow() {
        useWindows("command+left=home")

        press("command")
        press("c", upAtOnce: true)
        press("left", upAtOnce: true)
        release("command")

        expect("+left_control +c -c -left_control +home -home")
        expectNothingHeld()
    }

    func testNothingSticksWhateverIsPressed() {
        // Arrange
        var random = SystemRandomNumberGenerator()
        let keys = ["left_command", "right_command", "control", "left_option", "right_option", "shift", "tab", "a", "c", "eisu", "escape", "left"]
        for round in 0..<300 {
            useWindows("control+a=home", "command+left=alt+left", "c=control+x")
            var held: [String] = []

            // Act
            for _ in 0..<40 {
                let key = keys.randomElement(using: &random)!
                if let index = held.firstIndex(of: key) {
                    release(held.remove(at: index))
                } else if !press(key).isReleaseShortcut {
                    held.append(key)
                }
                if Int.random(in: 0..<8, using: &random) == 0 {
                    point(.down(.left))
                    point(.up(.left))
                }
            }
            held.shuffled().forEach(release)

            // Assert
            XCTAssertEqual(remoteDown, [], "round \(round)")
        }
    }
}
