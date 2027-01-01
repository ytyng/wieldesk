import CoreGraphics
import Foundation

/// An event tap in front of every other one, with its own thread, so that
/// neither a busy main thread nor a menu can hold up the keyboard.
final class KeyTap: @unchecked Sendable {
    enum Input {
        case event(CGEventType, CGEvent)
        /// macOS switched the tap off, and events may have been missed.
        case interrupted
    }

    /// NX_SYSDEFINED: the volume, brightness and playback keys.
    static let systemDefined = CGEventType(rawValue: 14)!

    /// - Returns: whether to keep the event from everyone else.
    private let handler: (Input) -> Bool
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    /// - Returns: nil if macOS refuses, as it does without the Accessibility
    ///   permission.
    init?(handler: @escaping (Input) -> Bool) {
        self.handler = handler
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, Self.systemDefined]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            // In front of the taps that exist now. Taps created later go in
            // front of this one, so it is made anew at each activation.
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, info in
                let tap = Unmanaged<KeyTap>.fromOpaque(info!).takeUnretainedValue()
                return tap.handle(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return nil }
        self.port = port
        source = CFMachPortCreateRunLoopSource(nil, port, 0)
        // Keeps itself alive until invalidate() has run on the tap's thread.
        let retained = Unmanaged.passRetained(self)
        retainedSelf = retained
        CFRunLoopAddSource(Self.runLoop, source, .commonModes)
    }

    private var retainedSelf: Unmanaged<KeyTap>?

    func invalidate() {
        guard let port, let source else { return }
        // Ends the interception now; the rest can wait for the thread.
        CGEvent.tapEnable(tap: port, enable: false)
        CFRunLoopPerformBlock(Self.runLoop, CFRunLoopMode.commonModes.rawValue) { [self] in
            CFRunLoopRemoveSource(Self.runLoop, source, .commonModes)
            CFMachPortInvalidate(port)
            self.port = nil
            self.source = nil
            retainedSelf?.release()
            retainedSelf = nil
        }
        CFRunLoopWakeUp(Self.runLoop)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            _ = handler(.interrupted)
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        return handler(.event(type, event))
    }

    private static let runLoop: CFRunLoop = {
        let isReady = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var runLoop: CFRunLoop!
        let thread = Thread {
            runLoop = CFRunLoopGetCurrent()
            // A run loop without any source returns at once.
            CFRunLoopAddSource(runLoop, CFRunLoopSourceCreate(nil, 0, &emptySourceContext), .commonModes)
            isReady.signal()
            CFRunLoopRun()
        }
        thread.name = "com.ytyng.wieldesk.keytap"
        thread.qualityOfService = .userInteractive
        thread.start()
        isReady.wait()
        return runLoop
    }()
}

private var emptySourceContext = CFRunLoopSourceContext()
