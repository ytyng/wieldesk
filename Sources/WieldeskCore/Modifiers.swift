/// The modifier bits of `CGEventFlags` and `NSEvent.ModifierFlags`, which share
/// their layout. The low word tells the left and the right key apart.
public enum ModifierBits {
    public static let capsLock: UInt = 1 << 16
    public static let shift: UInt = 1 << 17
    public static let control: UInt = 1 << 18
    public static let option: UInt = 1 << 19
    public static let command: UInt = 1 << 20

    /// The modifiers that make up a shortcut.
    public static let shortcut = shift | control | option | command
}

/// A modifier key on the keyboard.
public struct ModifierKey: Equatable, Sendable {
    public let keyCode: UInt16
    /// The bit both the left and the right key set.
    public let bit: UInt
    /// The bit only this key sets (`NX_DEVICE…KEYMASK`).
    public let deviceBit: UInt

    public static let capsLockKeyCode: UInt16 = 57

    /// Left before right: a source that does not say which side is held gets
    /// the left key.
    public static let all: [ModifierKey] = [
        ModifierKey(keyCode: 56, bit: ModifierBits.shift, deviceBit: 0x0002),
        ModifierKey(keyCode: 60, bit: ModifierBits.shift, deviceBit: 0x0004),
        ModifierKey(keyCode: 59, bit: ModifierBits.control, deviceBit: 0x0001),
        ModifierKey(keyCode: 62, bit: ModifierBits.control, deviceBit: 0x2000),
        ModifierKey(keyCode: 58, bit: ModifierBits.option, deviceBit: 0x0020),
        ModifierKey(keyCode: 61, bit: ModifierBits.option, deviceBit: 0x0040),
        ModifierKey(keyCode: 55, bit: ModifierBits.command, deviceBit: 0x0008),
        ModifierKey(keyCode: 54, bit: ModifierBits.command, deviceBit: 0x0010),
        // fn / Globe has one key, so no device bit of its own.
        ModifierKey(keyCode: 63, bit: 1 << 23, deviceBit: 1 << 23)
    ]

    public static func with(keyCode: UInt16) -> ModifierKey? {
        all.first { $0.keyCode == keyCode }
    }
}
