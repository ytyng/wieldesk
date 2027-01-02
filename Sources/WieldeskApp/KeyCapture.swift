import AppKit
import Carbon
import WieldeskCore

/// The one way keys reach a session: from the event tap while the keyboard is
/// captured, or from the window's own events where a tap is not possible. The
/// tap swallows what it sees, so a key never comes both ways.
///
/// Events come on the tap's thread and everything else on the main one. The
/// lock also covers sending, so that nothing can follow the key-ups of `stop`.
final class KeyCapture: @unchecked Sendable {
    private let lock = NSLock()
    private let session: RemoteSession
    private var translator: KeyTranslator
    @MainActor private var map: WieldeskCore.KeyMap
    private var layout: KeyboardLayout?
    /// Whether keys are the session's now, by whichever way.
    private var isSending = false
    private var tap: KeyTap?
    private let onReleaseShortcut: @MainActor () -> Void

    init(
        session: RemoteSession,
        releaseShortcut: KeyShortcut,
        map: WieldeskCore.KeyMap,
        onReleaseShortcut: @escaping @MainActor () -> Void
    ) {
        self.session = session
        self.onReleaseShortcut = onReleaseShortcut
        self.map = map
        translator = KeyTranslator(releaseShortcut: releaseShortcut, map: map)
    }

    /// Brings the tap and the key state in line with `state`.
    /// - Returns: false if a tap was wanted and macOS refused it.
    @MainActor
    func apply(_ state: CaptureState) -> Bool {
        guard state.sendsKeys else {
            stop()
            return true
        }
        let current = KeyboardLayout.current()
        lock.withLock {
            layout = current
            isSending = true
        }
        if !state.wantsTap {
            removeTap()
        } else if tap == nil {
            tap = KeyTap { [weak self] in self?.handle($0) ?? false }
            return tap != nil
        }
        return true
    }

    @MainActor
    func stop() {
        removeTap()
        lock.withLock {
            translator.releaseAll().forEach(session.send)
            isSending = false
        }
    }

    /// Counts from the next key on.
    @MainActor
    func change(to map: WieldeskCore.KeyMap) {
        guard map != self.map else { return }
        self.map = map
        lock.withLock { translator.change(to: map).forEach(session.send) }
    }

    /// Sends a pointer event, after the modifiers that belong to it.
    @MainActor
    func send(_ event: RemotePointerEvent) {
        // Together, or the tap's thread could let go of a modifier before the click.
        lock.withLock {
            translator.handle(event.action).forEach(session.send)
            session.send(event)
        }
    }

    @MainActor
    private func removeTap() {
        tap?.invalidate()
        tap = nil
    }

    /// A key event the window got.
    /// - Returns: false if the event is not for the session.
    @MainActor
    func handleWindowEvent(_ event: NSEvent) -> Bool {
        guard let cgEvent = event.cgEvent else { return false }
        let isCommandHeld = event.modifierFlags.contains(.command)
        return process(cgEvent.type, cgEvent, sendsUpAtOnce: isCommandHeld)
    }

    private func handle(_ input: KeyTap.Input) -> Bool {
        switch input {
        case .interrupted:
            // Key-ups may have been missed. What is still held comes back with
            // the next key's flags.
            lock.withLock { translator.releaseAll().forEach(session.send) }
            return false
        case .event(KeyTap.systemDefined, let event):
            guard lock.withLock({ isSending }), let event = NSEvent(cgEvent: event) else { return false }
            return MediaKey.isSwallowed(subtype: event.subtype.rawValue, data1: event.data1)
        case .event(let type, let event):
            return process(type, event, sendsUpAtOnce: false)
        }
    }

    private func process(_ type: CGEventType, _ event: CGEvent, sendsUpAtOnce: Bool) -> Bool {
        let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        let flags = UInt(event.flags.rawValue)
        let outcome: KeyTracker.Outcome? = lock.withLock {
            guard isSending else { return nil }
            let trackerEvent: KeyTracker.Event
            switch type {
            case .keyDown:
                let type = UInt32(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeyboardType))
                func text(isShifted: Bool) -> String? {
                    layout?.text(keyCode: keyCode, isShifted: isShifted, keyboardType: type)
                }
                trackerEvent = .down(
                    RemoteKey(
                        keyCode: keyCode,
                        text: text(isShifted: flags & ModifierBits.shift != 0),
                        plainText: text(isShifted: false),
                        shiftedText: text(isShifted: true)
                    ),
                    isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                )
            case .keyUp: trackerEvent = .up(keyCode: keyCode)
            case .flagsChanged: trackerEvent = .modifier(keyCode: keyCode)
            default: return nil
            }
            let outcome = translator.handle(trackerEvent, flags: flags, sendsUpAtOnce: sendsUpAtOnce && type == .keyDown)
            outcome.remote.forEach(session.send)
            // Nothing may follow until the main thread has taken the tap away.
            if outcome.isReleaseShortcut { isSending = false }
            return outcome
        }
        guard let outcome else { return false }
        if outcome.isReleaseShortcut {
            DispatchQueue.main.async { [onReleaseShortcut] in
                MainActor.assumeIsolated { onReleaseShortcut() }
            }
        }
        return outcome.isSwallowed
    }
}
