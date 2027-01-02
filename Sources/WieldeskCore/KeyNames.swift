/// The names of keys in a key map. Both sides of an entry use the same ones, so
/// that what was recorded from this keyboard can also be asked for remotely.
enum KeyNames {
    struct ModifierFamily: Equatable, Sendable {
        /// On this Mac.
        let name: String
        /// On the remote computer, by the PC's names.
        let remoteName: String
        let aliases: [String]
        let bit: UInt
        let left: UInt16
        let right: UInt16
    }

    /// In the order they are written.
    static let modifiers = [
        ModifierFamily(name: "control", remoteName: "control", aliases: ["ctrl"], bit: ModifierBits.control, left: 59, right: 62),
        ModifierFamily(name: "option", remoteName: "alt", aliases: [], bit: ModifierBits.option, left: 58, right: 61),
        ModifierFamily(name: "shift", remoteName: "shift", aliases: [], bit: ModifierBits.shift, left: 56, right: 60),
        ModifierFamily(
            name: "command", remoteName: "windows", aliases: ["cmd", "win"], bit: ModifierBits.command, left: 55, right: 54
        )
    ]

    /// Keys that no Mac keyboard has, with codes macOS does not use.
    enum Remote {
        static let muhenkan: UInt16 = 0xF001
        static let henkan: UInt16 = 0xF002
        static let henkanUltraVNC: UInt16 = 0xF003
        static let kanji: UInt16 = 0xF004
        static let zenkakuHankaku: UInt16 = 0xF005
        static let printScreen: UInt16 = 0xF006
        static let pause: UInt16 = 0xF007
        static let scrollLock: UInt16 = 0xF008
        static let numLock: UInt16 = 0xF009
    }

    static let remoteOnly: [(name: String, keyCode: UInt16)] = [
        ("muhenkan", Remote.muhenkan), ("henkan", Remote.henkan), ("henkan_ultravnc", Remote.henkanUltraVNC),
        ("kanji", Remote.kanji), ("zenkaku_hankaku", Remote.zenkakuHankaku), ("print_screen", Remote.printScreen),
        ("pause", Remote.pause), ("scroll_lock", Remote.scrollLock), ("num_lock", Remote.numLock)
    ]

    /// Keys known by their position.
    static let positions: [(name: String, keyCode: UInt16)] = [
        ("escape", 53), ("return", 36), ("space", 49), ("tab", 48), ("delete", 51), ("forward_delete", 117),
        ("left", 123), ("right", 124), ("down", 125), ("up", 126),
        ("home", 115), ("end", 119), ("page_up", 116), ("page_down", 121), ("insert", 114), ("menu", 110),
        ("eisu", 102), ("kana", 104), ("caps_lock", 57), ("fn", 63),
        ("f1", 122), ("f2", 120), ("f3", 99), ("f4", 118), ("f5", 96), ("f6", 97), ("f7", 98), ("f8", 100),
        ("f9", 101), ("f10", 109), ("f11", 103), ("f12", 111), ("f13", 105), ("f14", 107), ("f15", 113), ("f16", 106),
        ("f17", 64), ("f18", 79), ("f19", 80), ("f20", 90),
        ("keypad_0", 82), ("keypad_1", 83), ("keypad_2", 84), ("keypad_3", 85), ("keypad_4", 86), ("keypad_5", 87),
        ("keypad_6", 88), ("keypad_7", 89), ("keypad_8", 91), ("keypad_9", 92), ("keypad_period", 65),
        ("keypad_multiply", 67), ("keypad_plus", 69), ("keypad_divide", 75), ("keypad_minus", 78),
        ("keypad_equal", 81), ("keypad_enter", 76), ("keypad_clear", 71),
        ("mission_control", 160), ("launchpad", 131)
    ]

    /// No protocol has a symbol for fn.
    static func positions(isRemote: Bool) -> [(name: String, keyCode: UInt16)] {
        isRemote ? remoteOnly + positions.filter { $0.name != "fn" } : positions
    }

    private static let positionCodes = Set(positions.map(\.keyCode))

    /// Whether the position alone says what the key is. The layout still gives
    /// some of these a text, such as Space and Return.
    static func isPosition(_ keyCode: UInt16) -> Bool { positionCodes.contains(keyCode) }

    /// Keys known by what they type, wherever the layout has them. The position
    /// is that of a US keyboard.
    static let characters: [(name: String, character: Character, keyCode: UInt16)] = [
        ("a", 0), ("b", 11), ("c", 8), ("d", 2), ("e", 14), ("f", 3), ("g", 5), ("h", 4), ("i", 34), ("j", 38),
        ("k", 40), ("l", 37), ("m", 46), ("n", 45), ("o", 31), ("p", 35), ("q", 12), ("r", 15), ("s", 1), ("t", 17),
        ("u", 32), ("v", 9), ("w", 13), ("x", 7), ("y", 16), ("z", 6), ("0", 29), ("1", 18), ("2", 19), ("3", 20),
        ("4", 21), ("5", 23), ("6", 22), ("7", 26), ("8", 28), ("9", 25)
    ].map { ($0.0, Character($0.0), $0.1) } + [
        ("minus", "-", 27), ("equal", "=", 24), ("left_bracket", "[", 33), ("right_bracket", "]", 30),
        ("backslash", "\\", 42), ("semicolon", ";", 41), ("quote", "'", 39), ("comma", ",", 43), ("period", ".", 47),
        ("slash", "/", 44), ("grave", "`", 50)
    ]

    /// What one of `characters` types with Shift on a US keyboard.
    static func shifted(_ character: Character) -> String {
        let symbols = zip("0123456789-=[]\\;',./`", ")!@#$%^&*(_+{}|:\"<>?~")
        return symbols.first { $0.0 == character }.map { String($0.1) } ?? character.uppercased()
    }

    private static let aliases = [
        "esc": "escape", "enter": "return", "backspace": "delete",
        "japanese_eisuu": "eisu", "japanese_kana": "kana", "globe": "fn"
    ]

    static func normalized(_ name: some StringProtocol) -> String {
        let name = name.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "-", with: "_")
        return aliases[name] ?? name
    }

    /// - Returns: the family, and the key's code if the name says which side.
    static func modifier(_ name: String) -> (family: ModifierFamily, keyCode: UInt16?)? {
        for family in modifiers {
            let names = [family.name, family.remoteName] + family.aliases
            if names.contains(name) { return (family, nil) }
            if names.contains(where: { "left_\($0)" == name }) { return (family, family.left) }
            if names.contains(where: { "right_\($0)" == name }) { return (family, family.right) }
        }
        return nil
    }

    /// What a key types without modifiers, if a map can name it: by the layout,
    /// or by the position if the layout types something else, such as Cyrillic.
    static func character(of key: RemoteKey) -> Character? {
        let typed = (key.plainText ?? key.text)?.lowercased()
        if let match = characters.first(where: { String($0.character) == typed }) { return match.character }
        guard typed?.unicodeScalars.first?.isASCII != true else { return nil }
        return characters.first { $0.keyCode == key.keyCode }?.character
    }
}
