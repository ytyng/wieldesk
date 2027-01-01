import WieldeskCore
import XCTest
@testable import WieldeskVNC

@MainActor
final class VNCSessionTests: XCTestCase {
    private let credential = RemoteCredential(username: "user", password: "pässword")

    private func appleServer() throws -> FakeRFBServer {
        try FakeRFBServer(security: .apple(username: credential.username, password: credential.password))
    }

    private func connect(to server: FakeRFBServer, with credential: RemoteCredential? = nil) async -> Recorder {
        let recorder = Recorder(session: VNCSession(host: "127.0.0.1", port: server.port), credential: credential)
        recorder.session.connect()
        // A debug build takes long for two exponentiations with 4096-bit numbers.
        await recorder.wait(seconds: 240) { $0.state != .connecting }
        return recorder
    }

    func testSignsInToAMacWith4096BitKeysAndShowsItsScreen() async throws {
        // Arrange
        let server = try appleServer()

        // Act
        let recorder = await connect(to: server, with: credential)
        await recorder.wait { !$0.updates.isEmpty }

        // Assert
        XCTAssertEqual(recorder.state, .connected)
        XCTAssertEqual(recorder.askedForUsername, [true])
        let screen = try XCTUnwrap(recorder.framebuffer)
        XCTAssertEqual([screen.width, screen.height], [FakeRFBServer.width, FakeRFBServer.height])
        XCTAssertEqual(recorder.updates.first, CGRect(x: 0, y: 0, width: screen.width, height: screen.height))
        var pixel: [UInt8] = []
        screen.read { base, bytesPerRow in
            XCTAssertGreaterThanOrEqual(bytesPerRow, screen.width * 4)
            pixel = Array(UnsafeRawBufferPointer(start: base + bytesPerRow * (screen.height - 1), count: 4))
        }
        XCTAssertEqual(pixel, Array(FakeRFBServer.pixel[..<3]) + [255])
        recorder.session.disconnect()
    }

    func testAWrongPasswordIsAnAuthenticationFailure() async throws {
        let server = try appleServer()

        let recorder = await connect(to: server, with: RemoteCredential(username: "user", password: "wrong"))

        guard case .disconnected(let failure?) = recorder.state else {
            return XCTFail("\(String(describing: recorder.state))")
        }
        XCTAssertEqual(failure.kind, .authentication)
    }

    func testGivingUpInThePromptIsNoFailure() async throws {
        let server = try appleServer()

        let recorder = await connect(to: server, with: nil)

        XCTAssertEqual(recorder.state, .disconnected(nil))
    }

    func testAMacGetsTheSymbolsItTakesForCommandAndOption() async throws {
        // Arrange
        let server = try appleServer()
        let recorder = await connect(to: server, with: credential)
        let keys = [RemoteKey(keyCode: 55), RemoteKey(keyCode: 58), RemoteKey(keyCode: 8, text: "c")]

        // Act
        keys.forEach { recorder.session.send(RemoteKeyEvent(key: $0, isDown: true)) }
        keys.reversed().forEach { recorder.session.send(RemoteKeyEvent(key: $0, isDown: false)) }
        let messages = server.messages { $0.count >= 6 }

        // Assert: Hyper is Command and Meta is Option there.
        XCTAssertEqual(messages, [
            .key(symbol: 0xFFED, isDown: true), .key(symbol: 0xFFE7, isDown: true), .key(symbol: 0x63, isDown: true),
            .key(symbol: 0x63, isDown: false), .key(symbol: 0xFFE7, isDown: false), .key(symbol: 0xFFED, isDown: false)
        ])
        recorder.session.disconnect()
    }

    func testOtherServersGetSuperAndAlt() async throws {
        let server = try FakeRFBServer(security: .none)
        let recorder = await connect(to: server)

        recorder.session.send(RemoteKeyEvent(key: RemoteKey(keyCode: 55), isDown: true))
        recorder.session.send(RemoteKeyEvent(key: RemoteKey(keyCode: 58), isDown: true))
        let messages = server.messages { $0.count >= 2 }

        XCTAssertEqual(messages, [.key(symbol: 0xFFEB, isDown: true), .key(symbol: 0xFFE9, isDown: true)])
        recorder.session.disconnect()
    }

    func testKeyUpsSentJustBeforeDisconnectingArrive() async throws {
        // Arrange
        let server = try FakeRFBServer(security: .none)
        let recorder = await connect(to: server)
        let keyCodes: [UInt16] = [55, 56, 58, 59]

        // Act
        keyCodes.forEach { recorder.session.send(RemoteKeyEvent(key: RemoteKey(keyCode: $0), isDown: false)) }
        recorder.session.disconnect()
        let messages = server.messages { $0.count >= keyCodes.count }
        await recorder.wait { $0.state == .disconnected(nil) }

        // Assert
        XCTAssertEqual(messages.count, keyCodes.count)
        XCTAssertEqual(recorder.state, .disconnected(nil))
    }

    func testPointerAndWheel() async throws {
        // Arrange
        let server = try FakeRFBServer(security: .none)
        let recorder = await connect(to: server)
        let position = RemotePoint(x: 7, y: 3)

        // Act
        for action: RemotePointerEvent.Action in [.down(.left), .move, .up(.left), .down(.right), .up(.right), .scroll(x: 0, y: -2)] {
            recorder.session.send(RemotePointerEvent(action: action, position: position))
        }
        let messages = server.messages { $0.count >= 9 }

        // Assert: two separate steps down, and no button left pressed.
        let buttons: [UInt8] = [1, 1, 0, 4, 0, 16, 0, 16, 0]
        XCTAssertEqual(messages, buttons.map { .pointer(buttons: $0, x: 7, y: 3) })
        recorder.session.disconnect()
    }

    func testClipboardUsesMacRomanWithAMac() async throws {
        // Arrange
        let server = try appleServer()
        let recorder = await connect(to: server, with: credential)

        // Act
        let isSent = recorder.session.sendClipboard("é")
        let isJapaneseSent = recorder.session.sendClipboard("日本")
        let messages = server.messages { !$0.isEmpty }
        try server.sendCutText([0x8E])
        await recorder.wait { !$0.clipboard.isEmpty }

        // Assert
        XCTAssertTrue(isSent)
        XCTAssertFalse(isJapaneseSent)
        XCTAssertEqual(messages, [.cutText([0x8E])])
        XCTAssertEqual(recorder.clipboard, ["é"])
        recorder.session.disconnect()
    }

    func testAClosedConnectionIsReported() async throws {
        let server = try FakeRFBServer(security: .none)
        let recorder = await connect(to: server)

        server.closeClient()
        await recorder.wait { $0.state != .connected }

        guard case .disconnected(let failure?) = recorder.state else {
            return XCTFail("\(String(describing: recorder.state))")
        }
        XCTAssertEqual(failure.kind, .closed)
    }

    func testARefusedConnectionIsReported() async throws {
        // Arrange: a port that was free a moment ago.
        let port = try { try FakeRFBServer(security: .none).port }()
        let recorder = Recorder(session: VNCSession(host: "127.0.0.1", port: port), credential: nil)

        // Act
        recorder.session.connect()
        await recorder.wait { $0.state != .connecting }

        // Assert
        guard case .disconnected(let failure?) = recorder.state else {
            return XCTFail("\(String(describing: recorder.state))")
        }
        XCTAssertTrue([.refused, .closed].contains(failure.kind), "\(failure)")
    }
}

@MainActor
private final class Recorder: RemoteSessionDelegate {
    let session: VNCSession
    private let credential: RemoteCredential?
    private(set) var state = RemoteSessionState.connecting
    private(set) var askedForUsername: [Bool] = []
    private(set) var framebuffer: RemoteFramebuffer?
    private(set) var clipboard: [String] = []
    private let lock = NSLock()
    private nonisolated(unsafe) var rects: [CGRect] = []

    var updates: [CGRect] { lock.withLock { rects } }

    init(session: VNCSession, credential: RemoteCredential?) {
        self.session = session
        self.credential = credential
        session.delegate = self
    }

    func wait(seconds: TimeInterval = 10, until isDone: (Recorder) -> Bool) async {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !isDone(self), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func session(_ session: RemoteSession, didChange state: RemoteSessionState) {
        self.state = state
    }

    func session(
        _ session: RemoteSession,
        needsCredentialWithUsername needsUsername: Bool,
        reply: @escaping (RemoteCredential?) -> Void
    ) {
        askedForUsername.append(needsUsername)
        reply(credential)
    }

    func session(_ session: RemoteSession, didReplace framebuffer: RemoteFramebuffer) {
        self.framebuffer = framebuffer
    }

    func session(_ session: RemoteSession, didChange cursor: RemoteCursor?) {}

    func session(_ session: RemoteSession, didReceiveClipboard text: String) {
        clipboard.append(text)
    }

    nonisolated func session(_ session: RemoteSession, didUpdate rect: CGRect, of framebuffer: RemoteFramebuffer) {
        lock.withLock { rects.append(rect) }
    }
}
