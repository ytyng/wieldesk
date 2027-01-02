import WieldeskCore
import XCTest

final class OpenRequestTests: XCTestCase {
    private let saved = [
        Connection(name: "casper", host: "casper.local", username: "me", password: "secret"),
        Connection(name: "other port", host: "x", port: 5901),
        Connection(name: "gate", host: "localhost", ssh: SSHServer("me@bastion"), password: "secret")
    ]

    private func link(_ text: String) throws -> OpenRequest {
        try OpenRequest(link: XCTUnwrap(URL(string: text)))
    }

    private func typed(_ text: String, ssh: String? = nil) -> OpenRequest.Resolution {
        OpenRequest(target: .typed(text), ssh: ssh.flatMap(SSHServer.init)).resolve(in: saved, isLink: false)
    }

    private func error(_ text: String) -> LinkError? {
        do { _ = try link(text) } catch { return error as? LinkError }
        return nil
    }

    // MARK: Addresses

    func testAddresses() {
        XCTAssertEqual(ComputerAddress("a.local:5901"), ComputerAddress(host: "a.local", port: 5901))
        XCTAssertEqual(ComputerAddress("me@corp@a"), ComputerAddress(user: "me@corp", host: "a"))
        XCTAssertEqual(ComputerAddress("::1"), ComputerAddress(host: "::1"))
        XCTAssertEqual(ComputerAddress("me@[::1]:5901"), ComputerAddress(user: "me", host: "::1", port: 5901))
        XCTAssertEqual(ComputerAddress("me@[::1]:5901")?.text, "me@[::1]:5901")
        for text in ["", "@a", "a:", "a:port", "a:0", "a:65536", "a:+1", "[::1", "[::1]5", "a b", "a\u{202E}b", "a\nb"] {
            XCTAssertNil(ComputerAddress(text), text)
        }
    }

    func testAnSSHServerCannotBeAnOptionOrPartOfACommand() {
        for text in ["gate", "me@gate", "me@gate.example.com:2222", "first.last@corp@gate_1", "me@[fe80::1]:22", "::1"] {
            XCTAssertEqual(SSHServer(text)?.text, text)
        }
        for text in [
            "-oProxyCommand=x", "me@-gate", "-l@gate", "gate;x", "$(x)@gate", "`x`", "ga'te", "me@ga|te", "gate/x", "%h",
            "me:pass@gate", "ssh://gate", "gäte", "a b@gate", "me@fe80::1%en0", "gate\n"
        ] {
            XCTAssertNil(SSHServer(text), text)
        }
    }

    // MARK: Links

    func testALinkToASavedConnection() throws {
        XCTAssertEqual(try link("wieldesk://connect/casper"), OpenRequest(target: .saved("casper")))
        XCTAssertEqual(
            try link("WIELDESK://connect/other%20port?window=maximized"),
            OpenRequest(target: .saved("other port"), window: .maximized)
        )
        XCTAssertEqual(try link("wieldesk://connect/a%2Fb").target, .saved("a/b"))
    }

    func testALinkWithAnAddress() throws {
        XCTAssertEqual(
            try link("wieldesk://connect?host=a.local&port=5901&user=first.last@corp&ssh=me@gate:22&window=full-screen"),
            OpenRequest(
                target: .address(.vnc, ComputerAddress(user: "first.last@corp", host: "a.local", port: 5901)),
                ssh: SSHServer("me@gate:22"), window: .fullScreen
            )
        )
    }

    func testRefusesLinksThatAreNotExactlyRight() {
        let expected: [(String, LinkError)] = [
            ("wieldesk://open/casper", .malformed), ("wieldesk:connect/casper", .malformed), ("http://connect/casper", .malformed),
            ("wieldesk://connect/a/b", .malformed), ("wieldesk://connect/casper/", .malformed),
            ("wieldesk://connect/casper#x", .malformed), ("wieldesk://me@connect/casper", .malformed),
            ("wieldesk://connect:1/casper", .malformed),
            ("wieldesk://me:secret@connect/casper", .password), ("wieldesk://connect?host=a&password=secret", .password),
            ("wieldesk://connect/casper?Password=secret", .password),
            ("wieldesk://connect/casper?host=evil", .mixed), ("wieldesk://connect/casper?ssh=evil", .mixed),
            ("wieldesk://connect/casper?user=x", .mixed),
            ("wieldesk://connect", .host), ("wieldesk://connect?host=", .host), ("wieldesk://connect?host=-x", .host),
            ("wieldesk://connect?host=a%20b", .host), ("wieldesk://connect?host=c%D0%B0sper.local", .host),
            ("wieldesk://connect?host=a:5900", .host), ("wieldesk://connect?host=me@a", .host),
            ("wieldesk://connect?host=a&host=b", .unknownItem), ("wieldesk://connect?host=a&confirm=no", .unknownItem),
            ("wieldesk://connect?host=a&port=", .port), ("wieldesk://connect?host=a&port=0x50", .port),
            ("wieldesk://connect?host=a&user=", .user), ("wieldesk://connect?host=a&user=a%0Ab", .user),
            ("wieldesk://connect?host=a&user=a%E2%80%AEb", .user),
            ("wieldesk://connect?host=a&user=me:hunter2", .password),
            ("wieldesk://connect?host=a&user=me%20%20Saved%20connection:%20Office", .user),
            ("wieldesk://connect?host=a&user=a" + String(repeating: "%CC%81", count: 200), .user),
            ("wieldesk://connect?host=a&ssh=-oProxyCommand%3Dx", .ssh), ("wieldesk://connect?host=a&ssh=", .ssh),
            ("wieldesk://connect?host=a&window=hidden", .window), ("wieldesk://connect?host=a&protocol=rdp", .unsupportedProtocol)
        ]
        for (text, reason) in expected {
            XCTAssertEqual(error(text), reason, text)
        }
    }

    func testNoReasonHasThePasswordInIt() {
        for text in ["wieldesk://me:secret@connect/casper", "wieldesk://connect?host=a&password=secret"] {
            XCTAssertFalse(error(text)?.reason.contains("secret") ?? true)
        }
    }

    // MARK: What a request opens

    func testOnlyWhatIsSavedExactlySoOpensFromALinkWithoutAQuestion() throws {
        func resolve(_ text: String) throws -> OpenRequest.Resolution { try link(text).resolve(in: saved, isLink: true) }
        func asks(_ text: String) throws -> Bool {
            if case .ask = try resolve(text) { return true }
            return false
        }

        XCTAssertEqual(try resolve("wieldesk://connect/casper"), .open(saved[0]))
        XCTAssertEqual(try resolve("wieldesk://connect?host=casper.local"), .open(saved[0]))
        XCTAssertEqual(try resolve("wieldesk://connect?host=localhost&ssh=me@bastion"), .open(saved[2]))
        XCTAssertTrue(try asks("wieldesk://connect?host=casper.local&user=other"))
        XCTAssertTrue(try asks("wieldesk://connect?host=casper.local&port=5901"))
        XCTAssertTrue(try asks("wieldesk://connect?host=casper.local&ssh=evil"))
        XCTAssertTrue(try asks("wieldesk://connect?host=localhost"), "saved only behind the SSH server")
        XCTAssertTrue(try asks("wieldesk://connect?host=localhost&ssh=other@bastion"))
        XCTAssertTrue(try asks("wieldesk://connect?host=x"), "another port is saved")
        guard case .refuse = try resolve("wieldesk://connect/casper.local") else { return XCTFail("a name is no address") }
        // Not possible through the parser, but no link may get through here.
        let redirected = OpenRequest(target: .saved("casper"), ssh: SSHServer("evil")).resolve(in: saved, isLink: true)
        guard case .refuse = redirected else { return XCTFail("redirected") }
    }

    func testTheCommandLineFindsNamesThenAddresses() {
        XCTAssertEqual(typed("casper"), .open(saved[0]))
        XCTAssertEqual(typed("casper.local"), .open(saved[0]))
        XCTAssertEqual(typed("x"), .open(saved[1]), "the only port that is known")
        XCTAssertEqual(typed("x:5901"), .open(saved[1]))
        XCTAssertEqual(typed("localhost", ssh: "me@bastion"), .open(saved[2]))
        XCTAssertEqual(typed("new.local:5901"), .open(Connection(name: "new.local:5901", host: "new.local", port: 5901)))
        XCTAssertEqual(typed("localhost"), .open(Connection(name: "localhost", host: "localhost")))
        XCTAssertEqual(
            typed("you@casper.local"), .open(Connection(name: "you@casper.local", host: "casper.local", username: "you"))
        )
        guard case .refuse = typed("My Mac") else { return XCTFail("neither a name nor an address") }
        XCTAssertEqual(typed("me:hunter2@casper.local"), .refuse(OpenRequest.passwordProblem))
        XCTAssertEqual(typed("me:hunter2@not valid"), .refuse(OpenRequest.passwordProblem))
    }

    func testASessionOfAnotherUserIsNotTheSavedConnection() {
        // Arrange
        let saved = Connection(name: "casper.local", host: "casper.local", username: "me")
        let request = OpenRequest(target: .typed("bob@casper.local"))

        // Act
        guard case .open(let other) = request.resolve(in: [saved], isLink: false) else { return XCTFail("refused") }

        // Assert
        XCTAssertNil(ConnectionRow.session(for: saved, saved: [saved], sessions: [(id: 1, connection: other)]))
    }

    func testAnotherSSHServerDoesNotGetTheSavedPassword() {
        guard case .open(let changed) = typed("casper", ssh: "gate") else { return XCTFail("refused") }

        XCTAssertEqual(changed.ssh?.text, "gate")
        XCTAssertNil(changed.password)
        XCTAssertNotEqual(changed.keychainAccount, saved[0].keychainAccount)
        XCTAssertEqual(typed("gate", ssh: "me@bastion"), .open(saved[2]))
    }
}
