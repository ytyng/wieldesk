import XCTest
@testable import WieldeskCore

final class SettingCommandTests: XCTestCase {
    private func reason(_ command: String, timeout: TimeInterval = 10) -> String {
        do {
            _ = try SettingCommand.run(command, timeout: timeout)
            XCTFail("succeeded: \(command)")
            return ""
        } catch {
            return error.localizedDescription
        }
    }

    func testSplitting() {
        XCTAssertEqual(SettingCommand.split("op read  \"op://a b/c\" -"), ["op", "read", "op://a b/c", "-"])
        XCTAssertEqual(SettingCommand.split(#"a 'b "c' d\ e "f\"g\h" '' x'y'z"#), ["a", "b \"c", "d e", "f\"g\\h", "", "xyz"])
        XCTAssertEqual(SettingCommand.split("  "), [])
        XCTAssertNil(SettingCommand.split("a 'b"))
        XCTAssertNil(SettingCommand.split("a \\"))
    }

    func testMoreThanAPipeHoldsGoesBothWays() throws {
        let input = Data(repeating: 0x61, count: 1_000_000)

        XCTAssertEqual(try SettingCommand.run("cat", input: input), input)
        XCTAssertEqual(try SettingCommand.run("cat"), Data())
    }

    func testACommandMayLeaveItsInputUnread() {
        XCTAssertNoThrow(try SettingCommand.run("true", input: Data(repeating: 0x61, count: 1_000_000)))
    }

    func testAFailureShowsTheComplaintButNotTheOutput() {
        let text = reason("/bin/sh -c 'echo hunter2; echo not signed in >&2; exit 3'")

        XCTAssertTrue(text.contains("not signed in"), text)
        // Once, in the command itself.
        XCTAssertEqual(text.components(separatedBy: "hunter2").count, 2, text)
    }

    func testAComplaintThatQuotesTheInputIsNotShown() {
        func reason(_ script: String) -> String {
            do {
                _ = try SettingCommand.run("/bin/sh -c '\(script)'", input: Data("a:\n  password: \"hunter2\"\n".utf8))
                return "succeeded"
            } catch {
                return error.localizedDescription
            }
        }

        XCTAssertFalse(reason("cat >&2; exit 1").contains("hunter2"))
        XCTAssertTrue(reason("echo not signed in >&2; exit 1").hasSuffix("not signed in"))
    }

    func testAMissingProgramIsNamed() {
        XCTAssertTrue(reason("no-such-program-here x").contains("no-such-program-here"))
    }

    func testATimeoutEndsTheCommandAndItsChildren() {
        let start = Date()

        let text = reason("/bin/sh -c 'sleep 30 & sleep 30'", timeout: 0.5)

        XCTAssertTrue(text.contains("No answer"), text)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
