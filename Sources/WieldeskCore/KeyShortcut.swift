import Foundation

/// A keyboard shortcut written as in the configuration file:
/// "control+option+command+escape".
public struct KeyShortcut: Equatable, Sendable {
    public let keyCode: UInt16
    /// `ModifierBits` of the modifiers that have to be held.
    public let modifiers: UInt

    public static let defaultRelease = KeyShortcut(
        keyCode: 53,
        modifiers: ModifierBits.control | ModifierBits.option | ModifierBits.command
    )

    public init(keyCode: UInt16, modifiers: UInt) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// - Returns: nil if the text names an unknown key, or has no modifier
    ///   besides Shift: such a shortcut would take a key away from typing.
    public init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var modifiers: UInt = 0
        for name in parts.dropLast() {
            guard let bit = Self.modifierNames.first(where: { $0.names.contains(name) })?.bit else { return nil }
            modifiers |= bit
        }
        guard let name = parts.last, let keyCode = Self.keys.first(where: { $0.name == name })?.keyCode,
              modifiers & ~ModifierBits.shift != 0 else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// The form of the configuration file.
    public var text: String {
        let names = Self.modifierNames.filter { modifiers & $0.bit != 0 }.map { $0.names[0] }
        return (names + [Self.key(keyCode)?.name ?? "?"]).joined(separator: "+")
    }

    /// The form of a menu, "⌃⌥⌘Esc".
    public var symbols: String {
        Self.modifierNames.filter { modifiers & $0.bit != 0 }.map(\.symbol).joined()
            + (Self.key(keyCode)?.symbol ?? "?")
    }

    public func matches(keyCode: UInt16, modifierBits: UInt) -> Bool {
        keyCode == self.keyCode && modifierBits & ModifierBits.shortcut == modifiers
    }

    private static let modifierNames: [(names: [String], symbol: String, bit: UInt)] = [
        (["control", "ctrl"], "⌃", ModifierBits.control),
        (["option", "alt"], "⌥", ModifierBits.option),
        (["shift"], "⇧", ModifierBits.shift),
        (["command", "cmd"], "⌘", ModifierBits.command)
    ]

    private static func key(_ keyCode: UInt16) -> (name: String, symbol: String, keyCode: UInt16)? {
        keys.first { $0.keyCode == keyCode }
    }

    /// Letters and digits are positions on a US keyboard.
    private static let keys: [(name: String, symbol: String, keyCode: UInt16)] = [
        ("escape", "Esc", 53), ("return", "↩", 36), ("space", "Space", 49), ("tab", "⇥", 48),
        ("delete", "⌫", 51), ("left", "←", 123), ("right", "→", 124), ("down", "↓", 125), ("up", "↑", 126)
    ] + [
        ("a", 0), ("b", 11), ("c", 8), ("d", 2), ("e", 14), ("f", 3), ("g", 5), ("h", 4), ("i", 34),
        ("j", 38), ("k", 40), ("l", 37), ("m", 46), ("n", 45), ("o", 31), ("p", 35), ("q", 12), ("r", 15),
        ("s", 1), ("t", 17), ("u", 32), ("v", 9), ("w", 13), ("x", 7), ("y", 16), ("z", 6),
        ("0", 29), ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25),
        ("f1", 122), ("f2", 120), ("f3", 99), ("f4", 118), ("f5", 96), ("f6", 97), ("f7", 98), ("f8", 100),
        ("f9", 101), ("f10", 109), ("f11", 103), ("f12", 111)
    ].map { (name: $0.0, symbol: $0.0.uppercased(), keyCode: $0.1) }
}
