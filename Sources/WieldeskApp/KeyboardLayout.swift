import Carbon
import Foundation

/// The current keyboard layout, for finding what a key types. Taken on the main
/// thread, where the text input functions have to be called; the translation
/// itself works on any thread.
struct KeyboardLayout: @unchecked Sendable {
    private let data: Data

    @MainActor
    static func current() -> KeyboardLayout? {
        // With an input method such as Japanese this is the layout it types with.
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        return KeyboardLayout(data: Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data)
    }

    /// What the key types with or without Shift. ⌘, ⌥ and ⌃ are left out: they
    /// are keys of their own for the remote computer.
    func text(keyCode: UInt16, isShifted: Bool, keyboardType: UInt32) -> String? {
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.baseAddress!.assumingMemoryBound(to: UCKeyboardLayout.self),
                keyCode,
                UInt16(kUCKeyActionDown),
                isShifted ? UInt32(shiftKey >> 8) : 0,
                keyboardType,
                OptionBits(kUCKeyTranslateNoDeadKeysMask),
                &deadKeys,
                characters.count,
                &length,
                &characters
            )
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}
