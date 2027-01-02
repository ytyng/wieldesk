import XCTest
@testable import WieldeskCore

final class ConfigurationTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var file: ConfigurationFile { ConfigurationFile(url: folder.appendingPathComponent("wieldesk/config.yaml")) }

    override func setUpWithError() throws {
        // `temporaryDirectory` ignores TMPDIR, which a sandbox may set.
        let temporary = ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()
        folder = URL(fileURLWithPath: temporary).appendingPathComponent("wieldesk-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: file.url)
    }

    private func reasonForRefusing(_ text: String) throws -> String {
        try write(text)
        do {
            _ = try file.load()
            XCTFail("accepted: \(text)")
            return ""
        } catch let error as ConfigurationError {
            return error.reason
        }
    }

    func testAMissingOrEmptyFileGivesTheDefaults() throws {
        XCTAssertEqual(try file.load(), Configuration())

        for text in ["", "# nothing yet\n", "connections:\nsettings:\n"] {
            try write(text)
            XCTAssertEqual(try file.load(), Configuration(), text)
        }
    }

    func testAHandWrittenFile() throws {
        // Arrange
        try write("""
        settings:
          release_shortcut: ctrl+shift+f12
        connections:
          - name: casper
            host: casper.local
          - name: "2"
            protocol: vnc
            host: 192.168.0.2
            port: 5901
            username: me
        """)

        // Act
        let configuration = try file.load()

        // Assert
        XCTAssertEqual(configuration.releaseShortcut.text, "control+shift+f12")
        XCTAssertEqual(configuration.connections, [
            Connection(name: "casper", host: "casper.local", port: 5900),
            Connection(name: "2", host: "192.168.0.2", port: 5901, username: "me")
        ])
    }

    func testWhatIsWrittenReadsTheSame() throws {
        // Arrange: text YAML would take for something else if it were not quoted.
        let connections = [
            Connection(name: "yes", host: "a.local", username: "123"),
            Connection(name: "a: b # c", host: "::1", port: 1)
        ]

        // Act
        try file.update { $0.connections = connections }

        // Assert
        XCTAssertEqual(try file.load().connections, connections)
    }

    func testAnInvalidFileIsNeverOverwritten() throws {
        // Arrange
        let text = "connections: [oops\n"
        try write(text)

        // Act
        XCTAssertThrowsError(try file.update { $0.connections = [] })

        // Assert
        XCTAssertEqual(try String(contentsOf: file.url, encoding: .utf8), text)
        let files = try FileManager.default.contentsOfDirectory(atPath: file.url.deletingLastPathComponent().path)
        XCTAssertEqual(files, ["config.yaml"])
    }

    func testErrorsSayWhatAndWhere() throws {
        XCTAssertTrue(try reasonForRefusing("connections: [oops\n").contains("line"))
        XCTAssertTrue(try reasonForRefusing("connections:\n  - name: a\n").contains("\"host\" is missing"))
        XCTAssertTrue(try reasonForRefusing("connections:\n  - {name: a, host: b, protocol: rdp}\n").contains("rdp"))
        XCTAssertTrue(try reasonForRefusing("connections:\n  - {name: a, host: b, port: 70000}\n").contains("65535"))
        XCTAssertTrue(try reasonForRefusing("settings:\n  release_shortcut: escape\n").contains("escape"))
        XCTAssertTrue(
            try reasonForRefusing("connections:\n  - {name: a, host: b}\n  - {name: a, host: c}\n").contains("Two")
        )
        let second = try reasonForRefusing("connections:\n  - {name: a, host: b}\n  - {name: c}\n")
        XCTAssertTrue(second.hasPrefix("connections > item 2"), second)
    }

    func testAPasswordInTheFileIsRefused() throws {
        let reason = try reasonForRefusing("connections:\n  - {name: a, host: b, password: hunter2}\n")

        XCTAssertTrue(reason.contains("Keychain"))
        XCTAssertFalse(reason.contains("hunter2"))
    }

    func testThePasswordOfAConnectionIsNeverWritten() throws {
        try file.update { $0.connections = [Connection(name: "a", host: "b", password: "hunter2")] }

        XCTAssertFalse(try String(contentsOf: file.url, encoding: .utf8).contains("hunter2"))
    }

    func testTheOverrideCommandsSurviveAnUpdate() throws {
        // Arrange
        try write("config_override_command: op read \"op://a/b c\"\nconfig_override_write_command: store -\n")

        // Act
        try file.update { $0.connections = [] }

        // Assert
        XCTAssertEqual(try file.load().overrideCommand, "op read \"op://a/b c\"")
        XCTAssertEqual(try file.load().overrideWriteCommand, "store -")
        XCTAssertTrue(try reasonForRefusing("config_override_command: \"\"\n").contains("empty"))
    }

    func testASymbolicLinkIsWrittenThrough() throws {
        // Arrange
        let real = folder.appendingPathComponent("dotfiles.yaml")
        try Data("connections: []\n".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: real)

        // Act
        try file.update { $0.connections = [Connection(name: "a", host: "b")] }

        // Assert
        XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: file.url.path))
        XCTAssertTrue(try String(contentsOf: real, encoding: .utf8).contains("host: b"))
    }

    func testAddresses() {
        XCTAssertEqual(Connection(name: "a", host: "b").address, "b")
        XCTAssertEqual(Connection(name: "a", host: "b", port: 1).address, "b:1")
        XCTAssertEqual(Connection(name: "a", host: "::1", port: 1).address, "[::1]:1")
    }

    func testAnSSHServerIsSavedWithTheConnection() throws {
        // Arrange
        let direct = Connection(name: "a", host: "localhost"), tunnelled = Connection(name: "b", host: "localhost", ssh: SSHServer("me@gate:2222"))

        // Act
        try file.update { $0.connections = [direct, tunnelled] }

        // Assert
        XCTAssertEqual(try file.load().connections, [direct, tunnelled])
        XCTAssertTrue(try String(contentsOf: file.url, encoding: .utf8).contains("ssh: me@gate:2222"))
        XCTAssertNotEqual(direct.keychainAccount, tunnelled.keychainAccount)
        XCTAssertEqual(direct.keychainAccount, "vnc://localhost:5900", "passwords that are saved already are found")
        let reason = try reasonForRefusing("connections:\n  - name: a\n    host: b\n    ssh: -oProxyCommand=x\n")
        XCTAssertTrue(reason.contains("SSH server"), reason)
        XCTAssertNotNil(Connection(name: "a", host: "ho$t", ssh: SSHServer("gate")).problem)
    }

    func testNetworkErrorsAreSorted() {
        XCTAssertEqual(RemoteSessionFailure.kind(posixCode: EHOSTUNREACH), .unreachable)
        XCTAssertEqual(RemoteSessionFailure.kind(posixCode: ECONNREFUSED), .refused)
        XCTAssertEqual(RemoteSessionFailure.kind(posixCode: ETIMEDOUT), .timedOut)
        XCTAssertEqual(RemoteSessionFailure.kind(posixCode: ECONNRESET), .closed)
        XCTAssertEqual(RemoteSessionFailure.kind(dnsCode: -65554), .hostNotFound)
        XCTAssertEqual(RemoteSessionFailure.kind(dnsCode: -65570), .unreachable)
        XCTAssertTrue(RemoteSessionFailure(kind: .unreachable, detail: "").advice.contains("Local Network"))
    }
}
