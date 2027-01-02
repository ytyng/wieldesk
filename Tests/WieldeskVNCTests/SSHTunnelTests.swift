import RoyalVNCKit
import XCTest
@testable import WieldeskCore
@testable import WieldeskVNC

/// The system's own ssh and sshd, with keys and a configuration made for the
/// test. Nothing of `~/.ssh` is read.
@MainActor
final class SSHTunnelTests: XCTestCase {
    private var folder: URL!
    private var daemon: Process!
    private var port = 0
    private var configuration: String { folder.appendingPathComponent("config").path }

    override func setUp() async throws {
        // The daemon wants a folder that only its user can change.
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ssh-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for name in ["host", "user"] {
            try run("/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", path(name))
        }
        port = try FakeRFBServer.unusedPort()
        try write("sshd_config", """
            Port \(port)
            ListenAddress 127.0.0.1
            HostKey \(path("host"))
            AuthorizedKeysFile \(path("user.pub"))
            PidFile none
            StrictModes no
            UsePAM no
            PasswordAuthentication no
            PerSourcePenalties no
            """)
        let key = try String(contentsOfFile: path("host.pub"), encoding: .utf8)
        try write("known", "[127.0.0.1]:\(port) \(key)")
        try configure()
        daemon = Process()
        daemon.executableURL = URL(fileURLWithPath: "/usr/sbin/sshd")
        daemon.arguments = ["-D", "-e", "-f", path("sshd_config")]
        daemon.standardError = FileHandle.nullDevice
        try daemon.run()
        // A connection without a sign-in counts against the next ones, if the
        // daemon is not told otherwise above.
        let deadline = Date(timeIntervalSinceNow: 10)
        while !isListening(on: port), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
    }

    override func tearDown() async throws {
        daemon?.terminate()
        try? FileManager.default.removeItem(at: folder)
    }

    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    private func write(_ name: String, _ text: String) throws {
        try Data((text + "\n").utf8).write(to: folder.appendingPathComponent(name))
    }

    private func configure(_ more: String = "") throws {
        try write("config", """
            Host gate
              HostName 127.0.0.1
              Port \(port)
              IdentityFile \(path("user"))
              IdentitiesOnly yes
              IdentityAgent none
              UserKnownHostsFile \(path("known"))
              GlobalKnownHostsFile /dev/null
              \(more)
            """)
    }

    private func run(_ program: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, program)
    }

    private func isListening(on port: Int) -> Bool {
        let client = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(client) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(client, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    private func tunnel(to port: Int) throws -> SSHTunnel {
        SSHTunnel(to: "127.0.0.1", port: port, through: try XCTUnwrap(SSHServer("gate")), configuration: configuration)
    }

    private func connect(to port: Int) async throws -> Recorder {
        let session = VNCSession(host: "127.0.0.1", port: port, tunnel: try tunnel(to: port))
        let recorder = Recorder(session: session, credential: RemoteCredential(username: "user", password: "pässword"))
        session.connect()
        await recorder.wait(seconds: 30) { $0.state != .connecting }
        return recorder
    }

    /// The ssh processes of this test.
    private func processes() throws -> Int {
        let list = Process(), output = Pipe()
        list.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        list.arguments = ["-f", "ssh -F \(configuration)"]
        list.standardOutput = output
        try list.run()
        let text = String(decoding: try output.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
        return text.split(separator: "\n").count
    }

    private func expectNoProcess(seconds: TimeInterval = 5) async throws {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while try processes() > 0, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(try processes(), 0, "ssh is still there")
    }

    private func failure(_ recorder: Recorder) -> RemoteSessionFailure? {
        guard case .disconnected(let failure) = recorder.state else { return nil }
        return failure
    }

    func testASessionWorksThroughTheTunnelAndEndsIt() async throws {
        // Arrange
        let server = try FakeRFBServer(security: .apple(username: "user", password: "pässword"))

        // Act
        let recorder = try await connect(to: server.port)
        await recorder.wait { !$0.updates.isEmpty }
        let running = try processes()
        recorder.session.send(RemoteKeyEvent(key: RemoteKey(keyCode: 8, text: "c"), isDown: true))
        recorder.session.disconnect()
        await recorder.wait { $0.state != .connected }

        // Assert
        XCTAssertEqual(running, 1)
        XCTAssertFalse(recorder.updates.isEmpty)
        XCTAssertEqual(recorder.state, .disconnected(nil))
        try await expectNoProcess()
    }

    func testTheServersEndIsNotTheTunnelsFault() async throws {
        let server = try FakeRFBServer(security: .none)
        let recorder = try await connect(to: server.port)

        server.closeClient()
        await recorder.wait { $0.state != .connected }

        XCTAssertEqual(failure(recorder)?.kind, .closed)
        try await expectNoProcess()
    }

    func testSaysWhatSSHSaidIfNobodyListensBehindIt() async throws {
        let recorder = try await connect(to: try FakeRFBServer.unusedPort())

        XCTAssertEqual(failure(recorder)?.kind, .tunnel)
        XCTAssertTrue(failure(recorder)?.detail.contains("refused") ?? false, failure(recorder)?.detail ?? "")
        try await expectNoProcess()
    }

    func testAnUnknownHostKeyIsAnError() async throws {
        try write("known", "")

        let recorder = try await connect(to: 5900)

        XCTAssertEqual(failure(recorder)?.kind, .tunnel)
        XCTAssertTrue(failure(recorder)?.detail.contains("Host key verification failed") ?? false, failure(recorder)?.detail ?? "")
    }

    func testTheTunnelEndsWhenItsStreamIsClosedAsAfterACrash() async throws {
        // Arrange
        let server = try FakeRFBServer(security: .none)
        let stream = try tunnel(to: server.port).open()
        var greeting = [UInt8](repeating: 0, count: 12)
        XCTAssertEqual(read(stream, &greeting, 12), 12)

        // Act
        close(stream)

        // Assert
        try await expectNoProcess()
    }

    func testTheUsersConfigurationOpensNothingElse() async throws {
        // Arrange
        let forwarded = try FakeRFBServer.unusedPort()
        let mark = path("mark")
        try configure("""
            LocalForward 127.0.0.1:\(forwarded) 127.0.0.1:1
              PermitLocalCommand yes
              LocalCommand /usr/bin/touch \(mark)
              ControlMaster auto
              ControlPath \(path("control"))
              ForkAfterAuthentication yes
              RemoteCommand /usr/bin/touch \(mark)
            """)
        let server = try FakeRFBServer(security: .none)

        // Act
        let recorder = try await connect(to: server.port)
        let isForwarding = isListening(on: forwarded)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)

        // Assert
        XCTAssertEqual(recorder.state, .connected)
        XCTAssertFalse(isForwarding)
        XCTAssertFalse(files.contains("mark"))
        XCTAssertFalse(files.contains("control"))
        recorder.session.disconnect()
        try await expectNoProcess()
    }

    func testSSHEndsWithASessionThatIsGoneWhileConnecting() async throws {
        // Arrange
        let silent = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(silent) }
        let port = try FakeRFBServer.unusedPort()
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(silent, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(listen(silent, 4), 0)
        self.port = port
        try configure()
        var session: VNCSession? = VNCSession(host: "127.0.0.1", port: 5900, tunnel: try tunnel(to: 5900))
        session?.connect()
        let deadline = Date(timeIntervalSinceNow: 5)
        while try processes() == 0, Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(try processes(), 1)

        // Act
        session?.disconnect()
        session = nil

        // Assert
        try await expectNoProcess()
    }

    func testAnEndDuringTheHandshakeKeepsItsReason() {
        let error = VNCError.ConnectionError.closedDuringHandshake(
            handshakingPhase: "test", underlyingError: POSIXError(.ETIMEDOUT)
        )

        XCTAssertEqual(VNCSession.failure(error)?.kind, RemoteSessionFailure.kind(posixCode: ETIMEDOUT))
        XCTAssertNotEqual(VNCSession.failure(error)?.kind, .closed)
    }

    func testAProgramThatIsMissingIsAFailure() async throws {
        let tunnel = SSHTunnel(to: "a", port: 1, through: try XCTUnwrap(SSHServer("gate")), program: "/nowhere/ssh")
        let recorder = Recorder(session: VNCSession(host: "a", port: 1, tunnel: tunnel), credential: nil)

        recorder.session.connect()
        await recorder.wait { $0.state != .connecting }

        XCTAssertEqual(failure(recorder)?.kind, .tunnel)
    }

    func testTheServerComesAfterTheOptions() throws {
        let arguments = SSHTunnel.arguments(to: "::1", port: 5900, through: try XCTUnwrap(SSHServer("me@gate:2222")))

        XCTAssertEqual(Array(arguments.suffix(8)), ["-W", "[::1]:5900", "-l", "me", "-p", "2222", "--", "gate"])
        XCTAssertTrue(arguments.contains("BatchMode=yes"))
    }
}
