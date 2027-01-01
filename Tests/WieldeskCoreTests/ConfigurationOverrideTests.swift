import XCTest
@testable import WieldeskCore

final class ConfigurationOverrideTests: XCTestCase {
    private func override(_ yaml: String) throws -> ConfigurationOverride {
        try ConfigurationOverride(yaml: yaml, source: "op document get x")
    }

    func testItReplacesOnlyWhatItHas() throws {
        // Arrange
        var local = Configuration()
        local.connections = [Connection(name: "old", host: "old")]
        local.releaseShortcut = try XCTUnwrap(KeyShortcut("control+f1"))

        // Act
        let withConnections = try override("connections:\n  - {name: a, host: b, username: me, password: 0123}\n")
        let withSettings = try override("settings:\n  release_shortcut: control+f2\n")

        // Assert
        XCTAssertEqual(withConnections.applied(to: local).connections, [
            Connection(name: "a", host: "b", username: "me", password: "0123")
        ])
        XCTAssertEqual(withConnections.applied(to: local).releaseShortcut.text, "control+f1")
        XCTAssertEqual(withSettings.applied(to: local).connections, local.connections)
        XCTAssertEqual(withSettings.applied(to: local).releaseShortcut.text, "control+f2")
        XCTAssertEqual(try override("").applied(to: local), local)
        XCTAssertEqual(try override("connections: []\n").applied(to: local).connections, [])
    }

    func testReplacingTheConnectionsKeepsEverythingElse() throws {
        // Arrange
        let original = try override("other:\n  key: [1, two]\nconnections:\n  - {name: a, host: b}\n")
        let connections = [
            Connection(name: "a", host: "b", username: "me", password: "p: \"w\" # 'ü\\"),
            Connection(name: "c", host: "d", password: "123"),
            Connection(name: "e", host: "f", password: "yes")
        ]

        // Act
        let yaml = try original.yaml(replacing: connections)

        // Assert
        XCTAssertEqual(try override(yaml).connections, connections)
        XCTAssertTrue(yaml.contains("other:"))
        XCTAssertTrue(yaml.contains("two"))
        XCTAssertEqual(try override(try override("").yaml(replacing: connections)).connections, connections)
    }

    func testErrorsNeverShowAPassword() {
        for yaml in [
            "connections:\n  - name: a\n    password: hunter2\n   host: [\n",
            "connections:\n  - {name: a, password: hunter2}\n",
            "connections:\n  - {name: a, host: b, password: [hunter2]}\n",
            "connections:\n  - {name: a, host: b, password: hunter2, password: hunter2}\n",
            "connections:\n  - {name: a, host: b, protocol: hunter2}\n",
            "connections:\n  - {name: hunter2, host: b}\n  - {name: hunter2, host: c}\n",
            "connections:\n  - {name: a, host: b, port: hunter2}\n",
            "settings: {release_shortcut: hunter2}\n",
            "hunter2"
        ] {
            XCTAssertThrowsError(try override(yaml), yaml) { error in
                XCTAssertFalse(error.localizedDescription.contains("hunter2"), error.localizedDescription)
                XCTAssertTrue(error.localizedDescription.contains("op document get x"))
            }
        }
    }
}
