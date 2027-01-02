/// Turns the keys of this Mac into those of a `KeyMap`.
///
/// Windows opens the Start menu, or a window's menu bar, when the Windows or
/// the Alt key goes down and up with nothing in between. So a modifier is held
/// back until a key or a click needs it, and one that served a combination is
/// not sent at all. Pressed and released alone it is a tap, sent on release.
/// Where one was sent for a click, or too early, a tap of Control goes before
/// its up, so that it does not look alone.
struct KeyMapper {
    private enum ModifierState {
        /// Went down, and nothing else happened since.
        case fresh
        /// Used for a combination that stands for something else.
        case silent
        /// The remote computer has it down.
        case sent
    }

    private struct HeldModifier {
        let keyCode: UInt16
        var keys: [RemoteKey]
        var state = ModifierState.fresh
    }

    private let map: KeyMap
    private var modifiers: [HeldModifier] = []
    /// The other held keys, with what each was sent as, and the modifiers that
    /// its combination used up.
    private var held: [(keyCode: UInt16, keys: [RemoteKey], used: Set<UInt16>)] = []
    /// Modifiers that stay down after a combination with Tab, as long as its own
    /// are held: the list of windows closes when Alt goes up.
    private var switcher: (keys: [RemoteKey], owners: Set<UInt16>)?
    /// What the remote computer has down. A key that two held ones stand for is
    /// in it once, and goes up with the last of them.
    private var down: [RemoteKey] = []
    private var buttonCount = 0
    /// The Windows and Alt keys in `down` that no other key followed yet.
    private var lonely: [RemoteKey] = []

    private static let tab: UInt16 = 48
    /// Escape and the arrows, which work within the list of windows.
    private static let switcherKeys: Set<UInt16> = [53, 123, 124, 125, 126]
    private static let harmlessAlone: Set<UInt16> = [59, 62, 56, 60]
    private static let opensMenuAlone: Set<UInt16> = [55, 54, 58, 61]

    init(_ map: KeyMap) {
        self.map = map
    }

    mutating func handle(_ event: RemoteKeyEvent) -> [RemoteKeyEvent] {
        let keyCode = event.key.keyCode
        let isModifier = keyCode != ModifierKey.capsLockKeyCode && ModifierKey.with(keyCode: keyCode) != nil
        switch (isModifier, event.isDown) {
        case (true, true): return modifierDown(event.key)
        case (true, false): return modifierUp(keyCode)
        case (false, true): return keyDown(event.key)
        case (false, false):
            held.removeAll { $0.keyCode == keyCode }
            // A key may stand for Alt alone.
            return update(isTap: true)
        }
    }

    /// - Returns: what has to be sent before the pointer event.
    mutating func handle(_ action: RemotePointerEvent.Action) -> [RemoteKeyEvent] {
        switch action {
        case .up:
            buttonCount = max(0, buttonCount - 1)
            return []
        case .move:
            // For links that react to the pointer with Control. Not with other
            // modifiers held: Control and Shift together may change the layout.
            guard modifiers.count == 1, modifiers[0].state == .fresh,
                  modifiers[0].keys.allSatisfy({ Self.harmlessAlone.contains($0.keyCode) }) else { return [] }
        case .down: buttonCount += 1
        case .scroll: break
        }
        // In the list of windows the pointer may choose one.
        if switcher == nil { sendModifiers() }
        return update()
    }

    /// The ups of everything the remote computer has down. What is still held
    /// here counts as not pressed.
    mutating func releaseAll() -> [RemoteKeyEvent] {
        modifiers = []
        held = []
        switcher = nil
        return update()
    }

    private mutating func modifierDown(_ key: RemoteKey) -> [RemoteKeyEvent] {
        guard !modifiers.contains(where: { $0.keyCode == key.keyCode }) else { return [] }
        let isRight = KeyNames.modifiers.contains { $0.right == key.keyCode }
        let keys = map.target(of: key)?.remoteKeys(prefersRight: isRight) ?? [key]
        modifiers.append(HeldModifier(keyCode: key.keyCode, keys: keys))
        // In the middle of a drag it changes what the drag does.
        if buttonCount > 0, switcher == nil { sendModifiers() }
        return update()
    }

    private mutating func modifierUp(_ keyCode: UInt16) -> [RemoteKeyEvent] {
        guard let index = modifiers.firstIndex(where: { $0.keyCode == keyCode }) else { return [] }
        var events: [RemoteKeyEvent] = []
        if modifiers[index].state == .fresh, switcher == nil {
            for index in modifiers.indices where modifiers[index].state == .fresh { send(at: index) }
            events = update()
        }
        modifiers.remove(at: index)
        switcher?.owners.remove(keyCode)
        if switcher?.owners.isEmpty == true { switcher = nil }
        return events + update(isTap: !events.isEmpty)
    }

    private mutating func keyDown(_ key: RemoteKey) -> [RemoteKeyEvent] {
        if let repeated = held.first(where: { $0.keyCode == key.keyCode }), let sent = repeated.keys.last {
            // A modifier pressed meanwhile counts for the repeats, but not as a
            // part of the combination that the key already stands for.
            for index in modifiers.indices where modifiers[index].state == .fresh {
                if repeated.used.contains(modifiers[index].keyCode) {
                    modifiers[index].state = .silent
                } else {
                    send(at: index)
                }
            }
            let events = update()
            lonely = []
            return events + [RemoteKeyEvent(key: sent, isDown: true)]
        }
        var keys: [RemoteKey]
        var usedUp: Set<UInt16> = []
        if let (target, used) = map.combination(key, held: modifiers.map(\.keyCode)) {
            usedUp = used
            sendModifiers(except: used)
            keys = target.remoteKeys()
            let isSwitcher = keys.count > 1 && keys.last?.keyCode == Self.tab
            switcher = isSwitcher ? (Array(keys.dropLast()), used) : nil
        } else {
            if switcher == nil || !Self.switcherKeys.contains(key.keyCode) {
                switcher = nil
                sendModifiers()
            }
            keys = map.target(of: key)?.remoteKeys() ?? [key]
        }
        keys = typed(keys)
        let isDownAlready = keys.last.map(down.contains) ?? false
        held.append((key.keyCode, keys, usedUp))
        return update() + (isDownAlready ? [RemoteKeyEvent(key: keys.last!, isDown: true)] : [])
    }

    private mutating func sendModifiers(except silent: Set<UInt16> = []) {
        for index in modifiers.indices {
            if silent.contains(modifiers[index].keyCode) {
                modifiers[index].state = .silent
            } else {
                send(at: index)
            }
        }
    }

    /// A map may let a modifier type a character, which depends on the Shift
    /// that goes out with it, and not on what was down when it was pressed.
    private mutating func send(at index: Int) {
        guard modifiers[index].state != .sent else { return }
        modifiers[index].keys = typed(modifiers[index].keys)
        modifiers[index].state = .sent
    }

    /// The keys with what the last one types. That follows the Shift which the
    /// remote computer has, and a map can make that another one than this Mac's:
    /// servers press and release Shift by themselves if a character does not fit it.
    private func typed(_ keys: [RemoteKey]) -> [RemoteKey] {
        guard let last = keys.last else { return [] }
        if KeyNames.isPosition(last.keyCode) { return keys.dropLast() + [RemoteKey(keyCode: last.keyCode)] }
        let hasShift = (wanted + keys).contains { [56, 60].contains($0.keyCode) }
        let text = (hasShift ? last.shiftedText : last.plainText) ?? last.text
        // Two held keys may type the same, one of them by the map: to the remote
        // computer that is one key, wherever this Mac has them.
        let same = text == nil ? nil : down.first { $0.text == text }
        return keys.dropLast() + [same ?? RemoteKey(keyCode: last.keyCode, text: text)]
    }

    /// What the remote computer should have down.
    private var wanted: [RemoteKey] {
        modifiers.filter { $0.state == .sent }.flatMap(\.keys) + (switcher?.keys ?? []) + held.flatMap(\.keys)
    }

    /// Brings `down` in line with what is held: first the ups, then the downs.
    /// - Parameter isTap: whether a Windows or Alt key may go up alone, because
    ///   the user pressed it so.
    private mutating func update(isTap: Bool = false) -> [RemoteKeyEvent] {
        let wanted = wanted
        let ups = down.reversed().filter { !wanted.contains($0) }
        down.removeAll { !wanted.contains($0) }
        var downs: [RemoteKey] = []
        for key in wanted where !down.contains(key) && !downs.contains(key) { downs.append(key) }
        var events: [RemoteKeyEvent] = []
        for key in ups {
            if !isTap, lonely.contains(key) {
                // Control, by the side that is not held.
                let control = RemoteKey(keyCode: down.contains(RemoteKey(keyCode: 59)) ? 62 : 59)
                events += [RemoteKeyEvent(key: control, isDown: true), RemoteKeyEvent(key: control, isDown: false)]
                lonely = []
            }
            events.append(RemoteKeyEvent(key: key, isDown: false))
            lonely.removeAll { $0 == key }
        }
        for key in downs {
            events.append(RemoteKeyEvent(key: key, isDown: true))
            lonely = Self.opensMenuAlone.contains(key.keyCode) ? [key] : []
        }
        down += downs
        return events
    }
}

/// From the keyboard's events to what the remote computer is told: `KeyTracker`
/// for the keys as they are here, and the key map after it, if there is one.
/// The release shortcut is the tracker's, so no map can take it away.
public struct KeyTranslator {
    private var tracker: KeyTracker
    private var mapper: KeyMapper?

    public init(releaseShortcut: KeyShortcut, map: KeyMap) {
        tracker = KeyTracker(releaseShortcut: releaseShortcut)
        mapper = map.isEmpty ? nil : KeyMapper(map)
    }

    public mutating func handle(_ event: KeyTracker.Event, flags: UInt, sendsUpAtOnce: Bool = false) -> KeyTracker.Outcome {
        var outcome = tracker.handle(event, flags: flags, sendsUpAtOnce: sendsUpAtOnce)
        guard mapper != nil else { return outcome }
        outcome.remote = outcome.isReleaseShortcut ? mapper!.releaseAll() : outcome.remote.flatMap { mapper!.handle($0) }
        return outcome
    }

    /// - Returns: what has to be sent before the pointer event.
    public mutating func handle(_ action: RemotePointerEvent.Action) -> [RemoteKeyEvent] {
        mapper?.handle(action) ?? []
    }

    /// The key-ups for everything still held.
    public mutating func releaseAll() -> [RemoteKeyEvent] {
        let events = tracker.releaseAll()
        return mapper?.releaseAll() ?? events
    }

    /// A modifier that is held meanwhile comes back with the next key.
    /// - Returns: the key-ups for everything held by the old map.
    public mutating func change(to map: KeyMap) -> [RemoteKeyEvent] {
        let events = releaseAll()
        mapper = map.isEmpty ? nil : KeyMapper(map)
        return events
    }
}
