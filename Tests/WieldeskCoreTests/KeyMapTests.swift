import XCTest
@testable import WieldeskCore

final class KeyMapTests: XCTestCase {
    func testWindowsPreset() throws {
        let map = try XCTUnwrap(KeyMap.preset("windows"))

        XCTAssertEqual(map.entries.map(\.text), [
            "eisu=muhenkan", "kana=henkan_ultravnc", "left_command=left_control", "right_command=right_control",
            "control=windows", "left_option=windows", "right_option=right_alt", "command+tab=alt+tab"
        ])
        XCTAssertNil(KeyMap.preset("amiga"))
    }

    func testEntriesAreWrittenInOneWay() throws {
        for (typed, text) in [
            ("Cmd + Tab = Option+TAB", "command+tab=alt+tab"), ("japanese_eisuu=muhenkan", "eisu=muhenkan"),
            ("shift+control+a=win+left", "control+shift+a=windows+left"), ("right-alt=right_command", "right_option=right_windows"),
            ("control+.=esc", "control+period=escape"), ("left_command+equal=ctrl+plus", nil), ("a=", nil), ("=a", nil), ("a", nil),
            ("a=b=c", nil), ("muhenkan=a", nil), ("command+shift=a", nil), ("command+cmd+a=b", nil), ("a+b=c", nil)
        ] as [(String, String?)] {
            XCTAssertEqual(try? KeyMap.Entry(typed).text, text, typed)
        }
    }

    func testEveryNameCanBeUsed() {
        for name in KeyMap.sourceNames { XCTAssertEqual(try? KeyMap.Entry(from: name, to: "tab").from, name) }
        for name in KeyMap.targetNames {
            let entry = try? KeyMap.Entry(from: "tab", to: name)
            XCTAssertEqual(entry?.to, name)
            guard name != "fn", let key = entry?.target.remoteKeys().last else { continue }
            XCTAssertNotNil(KeySymbols.symbol(for: key), name)
        }
    }

    func testSymbolsOfTheJapaneseKeys() {
        func symbol(_ name: String) -> UInt32? {
            (try? KeyMap.Entry(from: "eisu", to: name)).flatMap { KeySymbols.symbol(for: $0.target.remoteKeys()[0]) }
        }
        XCTAssertEqual(symbol("muhenkan"), 0xFF22)
        XCTAssertEqual(symbol("henkan"), 0xFF23)
        XCTAssertEqual(symbol("henkan_ultravnc"), 0xFF3E)
    }

    func testRequestsChangeAMapCompletelyOrNotAtAll() throws {
        // Arrange
        let map = KeyMap([try KeyMap.Entry("a=b")])
        func apply(_ action: KeyMapRequest.Action) throws -> [String] {
            try KeyMapRequest(connection: "x", action: action).applied(to: map).entries.map(\.text)
        }

        // Act and assert
        XCTAssertEqual(try apply(.set(["A=c", "control+a=home"])), ["a=c", "control+a=home"])
        XCTAssertEqual(try apply(.remove(["a"])), [])
        XCTAssertEqual(try apply(.clear), [])
        XCTAssertEqual(try apply(.preset("windows")).count, 8)
        XCTAssertThrowsError(try apply(.set(["c=d", "nokey=d"])))
        XCTAssertThrowsError(try apply(.remove(["a", "b"])))
    }

    // MARK: YAML

    private func load(_ keys: String) throws -> Configuration {
        let file = ConfigurationFile(url: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).yaml"))
        defer { try? FileManager.default.removeItem(at: file.url) }
        try Data("connections:\n  - name: pc\n    host: pc.local\n    keys:\n\(keys)".utf8).write(to: file.url)
        let first = try file.load()
        XCTAssertEqual(try file.update { _ in }, first)
        XCTAssertEqual(try file.load(), first, "written and read again")
        return first
    }

    func testTheMapIsKeptInTheFileInItsOrder() throws {
        let map = try load("      control: windows\n      command+tab: alt+tab\n      a: 1\n      n: y\n      1: n\n").connections[0].keyMap

        XCTAssertEqual(map.entries.map(\.text), ["control=windows", "command+tab=alt+tab", "a=1", "n=y", "1=n"])
    }

    func testAConnectionWithoutAMapIsWrittenAsBefore() throws {
        let text = try String(decoding: JSONEncoder().encode(Connection(name: "a", host: "a")), as: UTF8.self)

        XCTAssertFalse(text.contains("keys"))
    }

    func testWrongEntriesAreNamed() {
        for (keys, reason) in [
            ("      eisu: nokey\n", "nokey"), ("      a: b\n      eisu: [1]\n", "item 2"),
            ("      cmd+tab: a\n      command+tab: b\n", "command+tab"), ("      muhenkan: a\n", "remote side")
        ] {
            XCTAssertThrowsError(try load(keys)) { XCTAssertTrue($0.localizedDescription.contains(reason), $0.localizedDescription) }
        }
    }

    func testErrorsAboutTheYAMLOfACommandDoNotShowIt() {
        let yaml = "connections:\n  - name: pc\n    host: pc\n    keys:\n      hunter2: hunter3\n"

        XCTAssertThrowsError(try ConfigurationOverride(yaml: yaml, source: "op")) {
            XCTAssertFalse($0.localizedDescription.contains("hunter"), $0.localizedDescription)
            XCTAssertTrue($0.localizedDescription.contains("keys > item 1"), $0.localizedDescription)
        }
    }

    func testTheYAMLOfACommandKeepsTheMap() throws {
        var connection = Connection(name: "pc", host: "pc", password: "x")
        connection.keyMap = try XCTUnwrap(KeyMap.preset("windows"))

        let yaml = try ConfigurationOverride(yaml: "connections: []", source: "op").yaml(replacing: [connection])

        XCTAssertEqual(try ConfigurationOverride(yaml: yaml, source: "op").connections, [connection])
    }
}

final class KeyRecorderTests: XCTestCase {
    private var recorder = KeyRecorder()

    func testAModifierAloneIsNamedWithItsSideWhenItGoesUp() {
        XCTAssertNil(recorder.modifier(keyCode: 54, flags: ModifierBits.command | 0x10))
        XCTAssertEqual(recorder.modifier(keyCode: 54, flags: 0), "right_command")
    }

    func testACombination() {
        _ = recorder.modifier(keyCode: 59, flags: ModifierBits.control | 1)

        XCTAssertEqual(recorder.key(RemoteKey(keyCode: 12, text: "a"), flags: ModifierBits.control | 1), "control+a")
        XCTAssertEqual(recorder.key(RemoteKey(keyCode: 102), flags: 0), "eisu")
        XCTAssertNil(recorder.key(RemoteKey(keyCode: 200, text: "§"), flags: 0))
    }

    func testSeveralModifiersAreNotOne() {
        _ = recorder.modifier(keyCode: 59, flags: ModifierBits.control)
        _ = recorder.modifier(keyCode: 55, flags: ModifierBits.control | ModifierBits.command)

        XCTAssertNil(recorder.modifier(keyCode: 59, flags: ModifierBits.command))
        XCTAssertNil(recorder.modifier(keyCode: 55, flags: 0))
    }
}
