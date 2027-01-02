import Foundation
import Network
import os
import RoyalVNCKit
import WieldeskCore

/// A VNC connection through RoyalVNCKit. Only the library's protocol side is
/// used: its view, its keyboard handling and its clipboard monitor would act
/// behind the back of Wieldesk's own.
public final class VNCSession: RemoteSession {
    public weak var delegate: RemoteSessionDelegate?

    private let connection: VNCConnection
    private let events = Events()
    private let pasteboard: ApplePasteboard
    private let tunnel: RemoteTunnel?
    @MainActor private var sentTexts = SentTexts()
    @MainActor private var hasEnded = false
    @MainActor private var isDisconnecting = false

    /// - Parameter tunnel: the way to the host, or nil for a direct connection.
    public init(host: String, port: Int, tunnel: RemoteTunnel? = nil) {
        self.tunnel = tunnel
        let connection = VNCConnection(
            settings: VNCConnection.Settings(
                isDebugLoggingEnabled: false,
                hostname: host,
                port: UInt16(clamping: port),
                isShared: true,
                isScalingEnabled: false,
                useDisplayLink: false,
                // Anything but .none lets key events through; the differences
                // only concern the library's own view.
                inputMode: .forwardKeyboardShortcutsIfNotInUseLocally,
                isClipboardRedirectionEnabled: false,
                colorDepth: .depth24Bit,
                frameEncodings: .default
            ),
            logger: SessionLogger()
        )
        self.connection = connection
        pasteboard = ApplePasteboard(
            send: { [weak connection] in connection?.sendForeignMessage($0) },
            receive: { [weak events] received in events?.onMain { $0.received(received) } }
        )
        events.session = self
        connection.delegate = events
        connection.foreignMessageHandler = { [weak connection, pasteboard] type, reader in
            guard connection?.isAppleRemoteDesktop == true else { return false }
            return try await pasteboard.handle(type: type, reader)
        }
        events.onConnected = { [weak connection, pasteboard] in
            if connection?.isAppleRemoteDesktop == true { pasteboard.start() }
        }
        connection.onServerCutText = { [weak self] text in
            DispatchQueue.main.async { self?.received(cutText: text) }
        }
    }

    @MainActor public func connect() {
        if let tunnel {
            do {
                connection.fileDescriptor = try tunnel.open()
            } catch {
                hasEnded = true
                let failure = RemoteSessionFailure(kind: .tunnel, detail: error.localizedDescription)
                events.onMain { $0.delegate?.session($0, didChange: .disconnected(failure)) }
                return
            }
        }
        connection.connect()
    }

    @MainActor public func disconnect() {
        guard !hasEnded, !isDisconnecting else { return }
        isDisconnecting = true
        // The key-ups sent just before have to leave first: a server may keep
        // the keys of a vanished client held.
        drain(attempts: 20)
    }

    @MainActor private func drain(attempts: Int) {
        guard connection.connectionState.status == .connected, connection.hasPendingMessages, attempts > 0 else {
            connection.disconnect()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [self] in
            drain(attempts: attempts - 1)
        }
    }

    public func send(_ event: RemoteKeyEvent) {
        guard let symbol = KeySymbols.symbol(for: event.key) else { return }
        if event.isDown {
            connection.keyDown(VNCKeyCode(symbol))
        } else {
            connection.keyUp(VNCKeyCode(symbol))
        }
    }

    @MainActor public func send(_ event: RemotePointerEvent) {
        let x = UInt16(clamping: event.position.x)
        let y = UInt16(clamping: event.position.y)
        switch event.action {
        case .move:
            connection.mouseMove(x: x, y: y)
        case .down(let button):
            connection.mouseButtonDown(button.vnc, x: x, y: y)
        case .up(let button):
            connection.mouseButtonUp(button.vnc, x: x, y: y)
        case .scroll(let stepsX, let stepsY):
            if stepsY != 0 {
                connection.mouseWheel(stepsY > 0 ? .up : .down, x: x, y: y, steps: UInt32(abs(stepsY)))
            }
            if stepsX != 0 {
                connection.mouseWheel(stepsX > 0 ? .left : .right, x: x, y: y, steps: UInt32(abs(stepsX)))
            }
        }
    }

    @MainActor public func sendClipboard(_ text: String) -> RemoteClipboardResult {
        guard connection.isAppleRemoteDesktop else {
            // All the protocol allows.
            guard text.canBeConverted(to: .isoLatin1) else { return .unsupportedCharacters }
            connection.sendCutText(text)
            return .sent
        }
        guard let message = ApplePasteboard.message(text: text) else { return .tooLarge }
        sentTexts.add(text)
        connection.sendForeignMessage(message)
        return .sent
    }

    /// Whoever closes the window lets go of the session before the library says
    /// that the connection has ended.
    deinit { tunnel?.end(hasFailed: false) { _ in } }

    @MainActor private func received(cutText: String) {
        guard !hasEnded, !connection.isAppleRemoteDesktop else { return }
        delegate?.session(self, didReceiveClipboard: cutText)
    }

    @MainActor private func received(_ received: ApplePasteboard.Received) {
        guard !hasEnded else { return }
        switch received {
        case .text(let text):
            // Taking it would replace the local clipboard, which may hold more
            // than text, with the bare text that was sent from it.
            guard !sentTexts.takeEcho(text) else { return }
            delegate?.session(self, didReceiveClipboard: text)
        case .tooLarge:
            delegate?.sessionDidRefuseClipboard(self)
        }
    }

    @MainActor fileprivate func changed(to state: VNCConnection.ConnectionState) {
        // The library can still report "connected" when the handshake finishes
        // while it is being told to disconnect.
        guard !hasEnded else { return }
        switch state.status {
        case .connecting:
            delegate?.session(self, didChange: .connecting)
        case .connected:
            delegate?.session(self, didChange: .connected)
        case .disconnecting:
            break
        case .disconnected:
            hasEnded = true
            let failure = isDisconnecting ? nil : state.error.flatMap(Self.failure)
            guard let tunnel else {
                delegate?.session(self, didChange: .disconnected(failure))
                return
            }
            // Seen from here a tunnel that broke is only a stream that ended.
            let mayBeTunnel = failure?.kind == .closed
            tunnel.end(hasFailed: mayBeTunnel) { [events] complaint in
                guard mayBeTunnel else { return }
                let reason = complaint.map { RemoteSessionFailure(kind: .tunnel, detail: $0) } ?? failure
                events.onMain { $0.delegate?.session($0, didChange: .disconnected(reason)) }
            }
            if !mayBeTunnel { delegate?.session(self, didChange: .disconnected(failure)) }
        }
    }

    /// - Returns: nil if the user gave up in the credential prompt.
    static func failure(_ error: Error) -> RemoteSessionFailure? {
        let detail = error.localizedDescription
        switch error {
        case VNCError.authentication(.noAuthenticationDataProvided):
            return nil
        case VNCError.authentication(.securityHandshakingFailed):
            return RemoteSessionFailure(kind: .authentication, detail: detail)
        case VNCError.authentication(.clientCouldNotDecideOnSecurityType):
            return RemoteSessionFailure(
                kind: .unsupported,
                detail: "It offers no way to sign in that Wieldesk knows."
            )
        case VNCError.authentication, VNCError.protocol:
            return RemoteSessionFailure(kind: .unsupported, detail: detail)
        case VNCError.connection(.failed(let underlying?)):
            return failure(underlying)
        // The library throws it with and without the wrapper.
        case VNCError.connection(.closedDuringHandshake(_, let underlying?)),
             VNCError.ConnectionError.closedDuringHandshake(_, let underlying?):
            return failure(underlying)
        case NWError.posix(let code):
            return RemoteSessionFailure(kind: RemoteSessionFailure.kind(posixCode: code.rawValue), detail: detail)
        case let error as POSIXError:
            return RemoteSessionFailure(kind: RemoteSessionFailure.kind(posixCode: error.code.rawValue), detail: detail)
        case NWError.dns(let code):
            return RemoteSessionFailure(kind: RemoteSessionFailure.kind(dnsCode: code), detail: detail)
        default:
            return RemoteSessionFailure(kind: .closed, detail: detail)
        }
    }
}

private extension RemoteMouseButton {
    var vnc: VNCMouseButton {
        switch self {
        case .left: .left
        case .middle: .middle
        case .right: .right
        }
    }
}

/// Keeps RoyalVNCKit's types out of the public interface, and brings its calls,
/// which come on arbitrary threads, to the main one.
private final class Events: VNCConnectionDelegate {
    weak var session: VNCSession?
    /// Called on the connection's thread, before any input can be sent.
    var onConnected: (() -> Void)?

    private let lock = NSLock()
    private var current: Screen?

    func onMain(_ body: @escaping @MainActor (VNCSession) -> Void) {
        DispatchQueue.main.async { [weak session] in
            guard let session else { return }
            MainActor.assumeIsolated { body(session) }
        }
    }

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {
        if connectionState.status == .connected { onConnected?() }
        onMain { $0.changed(to: connectionState) }
    }

    func connection(
        _ connection: VNCConnection,
        credentialFor authenticationType: VNCAuthenticationType,
        completion: @escaping (VNCCredential?) -> Void
    ) {
        DispatchQueue.main.async { [weak session] in
            MainActor.assumeIsolated {
                guard let session, let delegate = session.delegate else { return completion(nil) }
                let needsUsername = authenticationType.requiresUsername
                delegate.session(session, needsCredentialWithUsername: needsUsername) { credential in
                    completion(credential.map { Self.credential($0, needsUsername: needsUsername) })
                }
            }
        }
    }

    private static func credential(_ credential: RemoteCredential, needsUsername: Bool) -> VNCCredential {
        needsUsername
            ? VNCUsernamePasswordCredential(username: credential.username, password: credential.password)
            : VNCPasswordCredential(password: credential.password)
    }

    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {
        replaced(framebuffer)
    }

    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {
        replaced(framebuffer)
    }

    private func replaced(_ framebuffer: VNCFramebuffer) {
        let screen = Screen(framebuffer)
        lock.withLock { current = screen }
        onMain { $0.delegate?.session($0, didReplace: screen) }
    }

    func connection(
        _ connection: VNCConnection,
        didUpdateFramebuffer framebuffer: VNCFramebuffer,
        x: UInt16, y: UInt16, width: UInt16, height: UInt16
    ) {
        guard let session, let screen = lock.withLock({ current }), screen.framebuffer === framebuffer else { return }
        let rect = CGRect(x: Int(x), y: Int(y), width: Int(width), height: Int(height))
        session.delegate?.session(session, didUpdate: rect, of: screen)
    }

    func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {
        let image = cursor.isEmpty ? nil : cursor.cgImage
        let converted = image.map { RemoteCursor(image: $0, hotSpot: cursor.cgHotspot) }
        onMain { $0.delegate?.session($0, didChange: converted) }
    }
}

private final class Screen: RemoteFramebuffer {
    let framebuffer: VNCFramebuffer

    init(_ framebuffer: VNCFramebuffer) {
        self.framebuffer = framebuffer
    }

    var width: Int { Int(framebuffer.size.width) }
    var height: Int { Int(framebuffer.size.height) }

    func read(_ body: (UnsafeRawPointer, Int) -> Void) {
        framebuffer.allocator.lockReadOnly()
        body(framebuffer.surfaceAddress, width * 4)
        framebuffer.allocator.unlockReadOnly()
    }
}

/// Without the library's debug messages, which name every key that is sent.
private final class SessionLogger: VNCLogger {
    private let logger = Logger(subsystem: "com.ytyng.wieldesk", category: "vnc")
    var isDebugLoggingEnabled = false

    func logDebug(_ message: @autoclosure () -> String) {}
    func logInfo(_ message: String) { logger.info("\(message, privacy: .public)") }
    func logWarning(_ message: String) { logger.warning("\(message, privacy: .public)") }
    func logError(_ message: String) { logger.error("\(message, privacy: .public)") }
}
