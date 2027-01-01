import XCTest
@testable import WieldeskCore

final class KeyTests: XCTestCase {
    func testShortcutsReadAndWriteTheSame() throws {
        for text in ["control+option+command+escape", "option+shift+f12", "command+a"] {
            XCTAssertEqual(try XCTUnwrap(KeyShortcut(text)).text, text)
        }
        XCTAssertEqual(KeyShortcut("Ctrl + Alt + Cmd + Escape"), .defaultRelease)
        XCTAssertEqual(KeyShortcut.defaultRelease.symbols, "⌃⌥⌘Esc")
    }

    func testShortcutsThatWouldBreakTypingAreRefused() {
        for text in ["", "escape", "shift+a", "command", "command+", "command+nokey", "hyper+a"] {
            XCTAssertNil(KeyShortcut(text), text)
        }
    }

    func testAShortcutNeedsExactlyItsModifiers() {
        let shortcut = KeyShortcut.defaultRelease
        let bits = shortcut.modifiers

        XCTAssertTrue(shortcut.matches(keyCode: 53, modifierBits: bits | ModifierBits.capsLock | 0x29))
        XCTAssertFalse(shortcut.matches(keyCode: 53, modifierBits: ModifierBits.command | ModifierBits.option))
        XCTAssertFalse(shortcut.matches(keyCode: 53, modifierBits: bits | ModifierBits.shift))
        XCTAssertFalse(shortcut.matches(keyCode: 36, modifierBits: bits))
    }

    func testSymbolsOfTypedText() {
        XCTAssertEqual(KeySymbols.symbol(for: RemoteKey(keyCode: 0, text: "a")), 0x61)
        XCTAssertEqual(KeySymbols.symbol(for: RemoteKey(keyCode: 0, text: "A")), 0x41)
        XCTAssertEqual(KeySymbols.symbol(for: RemoteKey(keyCode: 93, text: "¥")), 0xA5)
        XCTAssertEqual(KeySymbols.symbol(for: RemoteKey(keyCode: 0, text: "ф")), 0x0100_0444)
    }

    func testSymbolsOfKeysThatTypeNothing() {
        let expected: [UInt16: UInt32] = [
            55: 0xFFEB, 58: 0xFFE9, 59: 0xFFE3, 56: 0xFFE1, // ⌘ ⌥ ⌃ ⇧
            51: 0xFF08, 117: 0xFFFF, 48: 0xFF09, 53: 0xFF1B, 123: 0xFF51, 122: 0xFFBE,
            102: 0xFF24, 104: 0xFF25 // 英数, かな
        ]
        for (keyCode, symbol) in expected {
            XCTAssertEqual(KeySymbols.symbol(for: RemoteKey(keyCode: keyCode, text: "\u{1B}")), symbol, "\(keyCode)")
        }
        XCTAssertNil(KeySymbols.symbol(for: RemoteKey(keyCode: 63)), "VNC has no fn key")
        XCTAssertNil(KeySymbols.symbol(for: RemoteKey(keyCode: 200, text: "\u{3}")))
    }

    func testEveryModifierHasASymbolExceptFn() {
        for modifier in ModifierKey.all where modifier.keyCode != 63 {
            XCTAssertNotNil(KeySymbols.symbol(for: RemoteKey(keyCode: modifier.keyCode)))
        }
    }
}
