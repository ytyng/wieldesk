/// X11 keysyms, which VNC sends, for the keys of a Mac keyboard.
///
/// Apple's server turns Hyper into Command and Meta into Option (and Alt and
/// Super both into Command). RoyalVNCKit swaps Super and Alt for those when the
/// server is Apple's, so the ordinary names are used here.
public enum KeySymbols {
    public static func symbol(for key: RemoteKey) -> UInt32? {
        if let symbol = special[key.keyCode] { return symbol }
        guard let scalar = key.text?.unicodeScalars.first, key.text?.unicodeScalars.count == 1,
              scalar.value >= 0x20, scalar.value != 0x7F else { return nil }
        // Latin-1 is its own keysym; the rest of Unicode has an offset.
        return scalar.value <= 0xFF ? scalar.value : 0x0100_0000 + scalar.value
    }

    private static let special: [UInt16: UInt32] = [
        56: 0xFFE1, 60: 0xFFE2, // Shift
        59: 0xFFE3, 62: 0xFFE4, // Control
        58: 0xFFE9, 61: 0xFFEA, // Option: Alt
        55: 0xFFEB, 54: 0xFFEC, // Command: Super
        57: 0xFFE5, // Caps Lock
        36: 0xFF0D, 48: 0xFF09, 49: 0x0020, 53: 0xFF1B,
        51: 0xFF08, 117: 0xFFFF, // Delete: BackSpace, Forward Delete: Delete
        123: 0xFF51, 126: 0xFF52, 124: 0xFF53, 125: 0xFF54,
        115: 0xFF50, 119: 0xFF57, 116: 0xFF55, 121: 0xFF56,
        114: 0xFF63, 110: 0xFF67, // Help: Insert, context menu
        // Keypad
        82: 0xFFB0, 83: 0xFFB1, 84: 0xFFB2, 85: 0xFFB3, 86: 0xFFB4,
        87: 0xFFB5, 88: 0xFFB6, 89: 0xFFB7, 91: 0xFFB8, 92: 0xFFB9,
        65: 0xFFAE, 67: 0xFFAA, 69: 0xFFAB, 75: 0xFFAF, 78: 0xFFAD, 81: 0xFFBD, 95: 0xFFAC,
        76: 0xFF8D, 71: 0xFF0B,
        // F1 to F20
        122: 0xFFBE, 120: 0xFFBF, 99: 0xFFC0, 118: 0xFFC1, 96: 0xFFC2, 97: 0xFFC3, 98: 0xFFC4,
        100: 0xFFC5, 101: 0xFFC6, 109: 0xFFC7, 103: 0xFFC8, 111: 0xFFC9, 105: 0xFFCA, 107: 0xFFCB,
        113: 0xFFCC, 106: 0xFFCD, 64: 0xFFCE, 79: 0xFFCF, 80: 0xFFD0, 90: 0xFFD1,
        // JIS: 英数 and かな. Apple's server takes Romaji and Hiragana for them.
        102: 0xFF24, 104: 0xFF25,
        // Apple's own symbols for the Launchpad and Mission Control keys.
        131: 0x1008_FD00, 160: 0x1008_FD02,
        KeyNames.Remote.muhenkan: 0xFF22, KeyNames.Remote.henkan: 0xFF23,
        // UltraVNC presses 変換 for Mae_Koho, and ignores Henkan.
        KeyNames.Remote.henkanUltraVNC: 0xFF3E,
        KeyNames.Remote.kanji: 0xFF21, KeyNames.Remote.zenkakuHankaku: 0xFF2A,
        KeyNames.Remote.printScreen: 0xFF61, KeyNames.Remote.pause: 0xFF13,
        KeyNames.Remote.scrollLock: 0xFF14, KeyNames.Remote.numLock: 0xFF7F
    ]
}
