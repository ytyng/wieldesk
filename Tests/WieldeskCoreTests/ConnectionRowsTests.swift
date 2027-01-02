import WieldeskCore
import XCTest

final class ConnectionRowsTests: XCTestCase {
    private func connection(_ name: String, _ host: String, user: String = "") -> Connection {
        Connection(name: name, host: host, username: user)
    }

    /// The names of the rows, with the session in each and a star for those not
    /// saved.
    private func rows(_ saved: [Connection], _ sessions: [(Int, Connection)]) -> [String] {
        ConnectionRow.make(saved: saved, sessions: sessions.map { (id: $0.0, connection: $0.1) }).map {
            $0.connection.name + ($0.session.map { " \($0)" } ?? "") + ($0.isSaved ? "" : "*")
        }
    }

    func testASessionIsInTheRowOfItsConnection() {
        let a = connection("a", "one"), b = connection("b", "two")

        XCTAssertEqual(rows([a, b], [(7, b)]), ["a", "b 7"])
    }

    func testASessionWithoutASavedConnectionHasARowOfItsOwn() {
        XCTAssertEqual(rows([connection("a", "one")], [(7, connection("two", "two"))]), ["a", "two 7*"])
    }

    func testARenamedConnectionKeepsItsSession() {
        XCTAssertEqual(rows([connection("new", "one")], [(7, connection("old", "one"))]), ["new 7"])
    }

    func testAnotherAddressIsAnotherComputer() {
        XCTAssertEqual(rows([connection("a", "two")], [(7, connection("a", "one"))]), ["a", "a 7*"])
    }

    func testADeletedConnectionDoesNotHandItsSessionToAnotherAccount() {
        let admin = connection("admin", "one", user: "admin"), guest = connection("guest", "one", user: "guest")

        XCTAssertEqual(rows([admin], [(7, guest)]), ["admin", "guest 7*"])
    }

    func testDoesNotGuessBetweenTwoConnectionsToTheSameServer() {
        XCTAssertEqual(
            rows([connection("b", "one"), connection("c", "one")], [(7, connection("a", "one"))]), ["b", "c", "a 7*"]
        )
    }

    func testTheNameWinsOverTheServerWhateverTheOrder() {
        let a = connection("a", "one"), b = connection("b", "one")

        XCTAssertEqual(rows([a], [(1, b), (2, a)]), ["a 2", "b 1*"])
    }

    func testSwappedNamesDoNotSwapTheSessions() {
        let saved = [connection("a", "two"), connection("b", "one")]

        XCTAssertEqual(rows(saved, [(1, connection("a", "one"))]), ["a", "b 1"])
    }

    func testWhileTheConnectionsAreReadAgainTheSessionsStay() {
        XCTAssertEqual(rows([], [(7, connection("a", "one"))]), ["a 7*"])
    }

    func testAnotherWayToTheSameAddressIsAnotherComputer() {
        let direct = Connection(name: "a", host: "localhost")
        let first = Connection(name: "a", host: "localhost", ssh: SSHServer("one"))
        let second = Connection(name: "a", host: "localhost", ssh: SSHServer("two"))

        XCTAssertEqual(rows([direct], [(1, first)]), ["a", "a 1*"])
        XCTAssertEqual(rows([first], [(1, second)]), ["a", "a 1*"])
        XCTAssertEqual(rows([first], [(1, first)]), ["a 1"])
    }

    func testFindsTheSessionThatWouldBeOpenedTwice() {
        // Arrange
        let saved = [connection("a", "one"), connection("b", "one", user: "me")]
        let sessions = [(id: 1, connection: saved[1]), (id: 2, connection: connection("x", "x"))]
        func session(_ connection: Connection) -> Int? {
            ConnectionRow.session(for: connection, saved: saved, sessions: sessions)
        }

        // Assert
        XCTAssertNil(session(saved[0]))
        XCTAssertEqual(session(saved[1]), 1)
        XCTAssertEqual(session(connection("whatever", "x")), 2)
        XCTAssertNil(session(connection("x", "x", user: "other")))
        XCTAssertNil(session(Connection(name: "x", host: "x", ssh: SSHServer("gate"))))
    }

    func testTheSelectionFollowsTheSession() {
        // Arrange
        let a = connection("a", "one"), b = connection("b", "two")
        let session = [(id: 7, connection: b)]
        let before = ConnectionRow.make(saved: [a, b], sessions: session)
        let meanwhile = ConnectionRow.make(saved: [], sessions: session)
        let after = ConnectionRow.make(saved: [a, connection("c", "two")], sessions: session)

        // Act
        let indices = [meanwhile, after].map { ConnectionRow.index(of: before[1], in: $0) }

        // Assert
        XCTAssertEqual(indices, [0, 1])
    }

    func testTheSelectionFollowsTheNameWithoutASession() {
        let rows = ConnectionRow.make(saved: [connection("a", "one"), connection("b", "two")], sessions: [])

        XCTAssertEqual(ConnectionRow.index(of: rows[1], in: rows), 1)
        XCTAssertEqual(ConnectionRow.index(of: rows[0], renamedTo: "b", in: rows), 1)
        XCTAssertEqual(ConnectionRow.index(of: nil, in: rows), 0)
        XCTAssertNil(ConnectionRow.index(of: rows[0], in: []))
    }
}
