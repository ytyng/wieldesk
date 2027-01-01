/// Turns keyboard events into what the remote computer is told, and remembers
/// which keys it believes are held, so that none of them can stick.
public struct KeyTracker {
    public enum Event: Equatable, Sendable {
        case down(RemoteKey, isRepeat: Bool)
        case up(keyCode: UInt16)
        /// A modifier key went down or up; the flags say which.
        case modifier(keyCode: UInt16)
    }

    public struct Outcome: Equatable, Sendable {
        /// Whether the event is kept from macOS and every other app.
        public var isSwallowed: Bool
        public var remote: [RemoteKeyEvent] = []
        public var isReleaseShortcut = false

        public init(isSwallowed: Bool, remote: [RemoteKeyEvent] = [], isReleaseShortcut: Bool = false) {
            self.isSwallowed = isSwallowed
            self.remote = remote
            self.isReleaseShortcut = isReleaseShortcut
        }
    }

    private let releaseShortcut: KeyShortcut
    /// In the order they went down, as they were sent: the up has to name the
    /// same key even if Shift changed in between.
    private var held: [RemoteKey] = []
    /// Modifiers macOS saw going down before the capture began. It has to see
    /// them go up too, or it believes they are held for good.
    private var knownLocally: Set<UInt16> = []
    /// Modifiers an event carried without any key behind them, as events made by
    /// other apps do, by the key they came with. Nothing will report them up.
    private var borrowed: [UInt16: [UInt16]] = [:]

    public init(releaseShortcut: KeyShortcut) {
        self.releaseShortcut = releaseShortcut
    }

    public var heldKeyCodes: [UInt16] { held.map(\.keyCode) }

    /// - Parameters:
    ///   - flags: the event's modifier flags, with the device bits.
    ///   - sendsUpAtOnce: for events that come through the window, where AppKit
    ///     does not deliver the key-up while ⌘ is held.
    public mutating func handle(_ event: Event, flags: UInt, sendsUpAtOnce: Bool = false) -> Outcome {
        switch event {
        case .down(let key, let isRepeat):
            down(key, isRepeat: isRepeat, flags: flags, sendsUpAtOnce: sendsUpAtOnce)
        case .up(let keyCode):
            up(keyCode)
        case .modifier(let keyCode):
            modifier(keyCode, flags: flags)
        }
    }

    /// The key-ups for everything still held, the last key first.
    public mutating func releaseAll() -> [RemoteKeyEvent] {
        defer {
            held = []
            knownLocally = []
            borrowed = [:]
        }
        return held.reversed().map { RemoteKeyEvent(key: $0, isDown: false) }
    }

    private mutating func down(_ key: RemoteKey, isRepeat: Bool, flags: UInt, sendsUpAtOnce: Bool) -> Outcome {
        if releaseShortcut.matches(keyCode: key.keyCode, modifierBits: flags) {
            return Outcome(isSwallowed: true, remote: releaseAll(), isReleaseShortcut: true)
        }
        if let sent = held.first(where: { $0.keyCode == key.keyCode }) {
            let down = RemoteKeyEvent(key: sent, isDown: true)
            return Outcome(isSwallowed: true, remote: [down] + (sendsUpAtOnce ? release(key.keyCode) : []))
        }
        // A repeat of a key the remote does not hold: it went down before the
        // capture began, and belongs to whatever had the keyboard then.
        if isRepeat, !sendsUpAtOnce { return Outcome(isSwallowed: true) }
        var remote = sync(flags: flags, borrower: key.keyCode)
        remote.append(RemoteKeyEvent(key: key, isDown: true))
        held.append(key)
        if sendsUpAtOnce { remote += release(key.keyCode) }
        return Outcome(isSwallowed: true, remote: remote)
    }

    private mutating func up(_ keyCode: UInt16) -> Outcome {
        let remote = release(keyCode)
        return Outcome(isSwallowed: !remote.isEmpty, remote: remote)
    }

    private mutating func modifier(_ keyCode: UInt16, flags: UInt) -> Outcome {
        if keyCode == ModifierKey.capsLockKeyCode {
            // One event per press, whether the light goes on or off.
            let key = RemoteKey(keyCode: keyCode)
            return Outcome(isSwallowed: true, remote: [
                RemoteKeyEvent(key: key, isDown: true),
                RemoteKeyEvent(key: key, isDown: false)
            ])
        }
        guard let modifier = ModifierKey.with(keyCode: keyCode) else { return Outcome(isSwallowed: false) }
        if Self.isHeld(modifier, flags: flags) {
            guard !heldKeyCodes.contains(keyCode) else { return Outcome(isSwallowed: true) }
            return Outcome(isSwallowed: true, remote: [press(keyCode)])
        }
        let isKnownLocally = knownLocally.contains(keyCode)
        let remote = release(keyCode)
        return Outcome(isSwallowed: !remote.isEmpty && !isKnownLocally, remote: remote)
    }

    /// Brings the remote modifiers in line with `flags`, for one that went down
    /// before the capture began or whose up was missed.
    private mutating func sync(flags: UInt, borrower: UInt16) -> [RemoteKeyEvent] {
        var events: [RemoteKeyEvent] = []
        for bit in [ModifierBits.control, ModifierBits.option, ModifierBits.shift, ModifierBits.command] {
            let family = ModifierKey.all.filter { $0.bit == bit }
            let heldFamily = family.filter { heldKeyCodes.contains($0.keyCode) }
            guard flags & bit != 0 else {
                heldFamily.forEach { events += release($0.keyCode) }
                continue
            }
            let named = family.filter { flags & $0.deviceBit != 0 }
            if !named.isEmpty {
                for modifier in named where !heldFamily.contains(modifier) {
                    knownLocally.insert(modifier.keyCode)
                    events.append(press(modifier.keyCode))
                }
            } else if heldFamily.isEmpty {
                borrowed[borrower, default: []].append(family[0].keyCode)
                events.append(press(family[0].keyCode))
            }
        }
        return events
    }

    private mutating func press(_ modifierKeyCode: UInt16) -> RemoteKeyEvent {
        let key = RemoteKey(keyCode: modifierKeyCode)
        held.append(key)
        return RemoteKeyEvent(key: key, isDown: true)
    }

    private mutating func release(_ keyCode: UInt16) -> [RemoteKeyEvent] {
        knownLocally.remove(keyCode)
        guard let index = held.firstIndex(where: { $0.keyCode == keyCode }) else { return [] }
        var events = [RemoteKeyEvent(key: held.remove(at: index), isDown: false)]
        for modifier in borrowed.removeValue(forKey: keyCode) ?? [] {
            events += release(modifier)
        }
        return events
    }

    private static func isHeld(_ modifier: ModifierKey, flags: UInt) -> Bool {
        let family = ModifierKey.all.filter { $0.bit == modifier.bit }
        let hasDeviceBits = family.contains { flags & $0.deviceBit != 0 }
        return hasDeviceBits ? flags & modifier.deviceBit != 0 : flags & modifier.bit != 0
    }
}

/// The volume, brightness and playback keys. They are no key events but
/// "system defined" ones, and no protocol here can carry them, so all that is
/// decided is whether the local Mac may act on them.
public enum MediaKey {
    /// NX_SUBTYPE_AUX_CONTROL_BUTTONS
    private static let subtype: Int16 = 8
    /// NX_KEYTYPE_CAPS_LOCK (also sent as a key event) and NX_POWER_KEY.
    private static let localKeyTypes = [4, 6]

    /// - Parameter data1: the event's `data1`, with the key type in its upper half.
    public static func isSwallowed(subtype: Int16, data1: Int) -> Bool {
        subtype == Self.subtype && !localKeyTypes.contains((data1 >> 16) & 0xFFFF)
    }
}
