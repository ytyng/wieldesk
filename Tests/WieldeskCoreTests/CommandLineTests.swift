import XCTest
@testable import WieldeskCore

final class CommandLineArgumentsTests: XCTestCase {
    private func parse(_ arguments: String...) throws -> CommandLineArguments { try CommandLineArguments(arguments) }

    private func problem(_ arguments: String...) -> String? {
        do { _ = try CommandLineArguments(arguments) } catch { return (error as? CommandLineArguments.Problem)?.reason }
        return nil
    }

    private func open(_ target: OpenRequest.Target, ssh: String? = nil, window: WindowMode? = nil) -> CommandLineArguments {
        .open(OpenRequest(target: target, ssh: ssh.flatMap(SSHServer.init), window: window))
    }

    func testTargetsAndOptionsInAnyOrder() {
        XCTAssertEqual(try parse(), .show)
        XCTAssertEqual(try parse("casper", "--full-screen"), open(.typed("casper"), window: .fullScreen))
        XCTAssertEqual(try parse("--maximized", "a", "--ssh", "me@gate"), open(.typed("a"), ssh: "me@gate", window: .maximized))
        XCTAssertEqual(try parse("--ssh=gate:22", "localhost:5900"), open(.typed("localhost:5900"), ssh: "gate:22"))
        XCTAssertEqual(
            try parse("vnc://First%20Last@10.0.0.1:5900/"),
            open(.address(.vnc, ComputerAddress(user: "First Last", host: "10.0.0.1", port: 5900)))
        )
        XCTAssertEqual(try parse("casper", "--help"), .help)
        XCTAssertEqual(try parse("--version"), .version)
    }

    func testEveryNameCanBeOpened() {
        XCTAssertEqual(try parse("open", "casper"), open(.typed("casper")))
        XCTAssertEqual(try parse("open", "open"), open(.typed("open")))
        XCTAssertEqual(try parse("open", "connection"), open(.typed("connection")))
        XCTAssertEqual(try parse("--full-screen", "open", "connection"), open(.typed("connection"), window: .fullScreen))
        XCTAssertEqual(try parse("--", "connection"), open(.typed("connection")))
        XCTAssertEqual(try parse("--", "--help"), open(.typed("--help")))
        XCTAssertTrue(problem("connection")?.contains("wieldesk open connection") ?? false)
    }

    func testKeyMaps() {
        func request(_ action: KeyMapRequest.Action, _ name: String = "My PC") -> CommandLineArguments {
            .keyMap(KeyMapRequest(connection: name, action: action))
        }
        func keys(_ arguments: String...) throws -> CommandLineArguments {
            try CommandLineArguments(["connection", "keys"] + arguments)
        }
        XCTAssertEqual(try keys("show", "My PC"), request(.show))
        XCTAssertEqual(try keys("set", "My PC", "eisu=muhenkan", "control+a=home"), request(.set(["eisu=muhenkan", "control+a=home"])))
        XCTAssertEqual(try keys("remove", "My PC", "control+a"), request(.remove(["control+a"])))
        XCTAssertEqual(try keys("preset", "My PC", "windows"), request(.preset("windows")))
        XCTAssertEqual(try keys("clear", "--", "-pc"), request(.clear, "-pc"))
        XCTAssertEqual(try keys("names"), .keyNames)
        XCTAssertEqual(try keys("show", "names"), request(.show, "names"))
        XCTAssertEqual(try keys("set", "--help"), .help)
        for wrong in [
            [], ["show"], ["show", "a", "b"], ["set", "a"], ["set", "a", "eisu"], ["set", "a", "nokey=tab"], ["set", "a", "muhenkan=eisu"],
            ["remove", "a", "nokey"], ["preset", "a"], ["preset", "a", "amiga"], ["change", "a"], ["show", "-a"], ["clear", "a", "--force"]
        ] {
            XCTAssertThrowsError(try CommandLineArguments(["connection", "keys"] + wrong), "\(wrong)")
        }
        XCTAssertThrowsError(try parse("--full-screen", "connection", "keys", "show", "a"))
    }

    func testMistakes() {
        for arguments in [
            ["a", "b"], ["--full-screen", "--maximized", "a"], ["--full-screen"], ["open"], ["--ssh"], ["a", "--ssh"], ["--ssh", "gate"],
            ["a", "--ssh", "x", "--ssh", "y"], ["a", "--ssh", "-oProxyCommand=x"], ["a", "--unknown"], ["a", "--connect"], [""],
            ["http://a"], ["wieldesk://connect/a"], ["vnc://"], ["vnc://a/b"], ["vnc://a?x=1"]
        ] {
            XCTAssertThrowsError(try CommandLineArguments(arguments), "\(arguments)")
        }
    }

    func testAPasswordIsRefusedAndNotRepeated() throws {
        let reason = try XCTUnwrap(problem("vnc://me:secret@casper.local"))

        XCTAssertTrue(reason.contains("password"))
        XCTAssertFalse(reason.contains("secret"))
    }
}

final class CommandSocketTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        // Short: the path of a socket has little room.
        folder = URL(fileURLWithPath: "/tmp/wd-\(UUID().uuidString.prefix(8))")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func testARequestArrivesAndAProblemComesBack() throws {
        // Arrange
        let request = OpenRequest(
            target: .address(.vnc, ComputerAddress(user: "私", host: "a", port: 1)), ssh: SSHServer("me@gate"), window: .maximized
        )
        XCTAssertTrue(try CommandSocket.listen(in: folder) {
            $0 == .open(request) ? AppAnswer(output: "done") : AppAnswer(problem: "another one")
        })

        // Act
        let answer = try CommandSocket.send(.open(request), in: folder)

        // Assert
        XCTAssertEqual(answer?.output, "done")
        XCTAssertThrowsError(try CommandSocket.send(.open(OpenRequest(target: .typed("b"))), in: folder)) {
            XCTAssertEqual($0 as? CommandSocket.Refusal, CommandSocket.Refusal(reason: "another one"))
        }
    }

    func testNobodyListens() throws {
        XCTAssertNil(try CommandSocket.send(.open(OpenRequest(target: .typed("a"))), in: folder))
    }

    func testOnlyOneCopyListens() throws {
        XCTAssertTrue(try CommandSocket.listen(in: folder) { _ in AppAnswer() })

        XCTAssertFalse(try CommandSocket.listen(in: folder) { _ in AppAnswer(problem: "the second") })

        XCTAssertNotNil(try CommandSocket.send(.open(OpenRequest(target: .typed("a"))), in: folder))
    }

    func testTheSocketThatACrashLeftBehindIsReplaced() throws {
        // Arrange
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let nc = Process()
        nc.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
        nc.arguments = ["-lU", folder.appendingPathComponent("command.sock").path]
        try nc.run()
        while !FileManager.default.fileExists(atPath: folder.appendingPathComponent("command.sock").path), nc.isRunning { usleep(10_000) }
        kill(nc.processIdentifier, SIGKILL)
        nc.waitUntilExit()
        let request = AppCommand.open(OpenRequest(target: .typed("a")))

        // Act
        let answerBefore = try CommandSocket.send(request, in: folder)
        let isListening = try CommandSocket.listen(in: folder) { _ in AppAnswer() }

        // Assert
        XCTAssertNil(answerBefore)
        XCTAssertTrue(isListening)
        XCTAssertNotNil(try CommandSocket.send(request, in: folder))
    }

    func testTheFolderIsClosedToOthers() throws {
        // Arrange
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o777])

        // Act
        _ = try CommandSocket.listen(in: folder) { _ in AppAnswer() }

        // Assert
        for (path, mode) in [(folder.path, 0o700), (folder.appendingPathComponent("command.sock").path, 0o600)] {
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, mode, path)
        }
    }

    func testAFolderThatIsALinkIsNotUsed() throws {
        let target = folder.appendingPathExtension("target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: target) }
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: target)

        XCTAssertThrowsError(try CommandSocket.listen(in: folder) { _ in AppAnswer() })
    }
}

final class CommandInstallationTests: XCTestCase {
    private var folder: URL!
    private var installation: CommandInstallation!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("it's \"a\" $HOME \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        installation = CommandInstallation(
            executable: folder.path + "/Wieldesk.app/Contents/MacOS/wieldesk", link: folder.path + "/bin/wieldesk"
        )
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func run(replacing old: String?) throws -> Int32 {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", installation.script(replacing: old)]
        try shell.run()
        shell.waitUntilExit()
        return shell.terminationStatus
    }

    private func makeLink(to target: String) throws {
        try FileManager.default.createDirectory(atPath: folder.path + "/bin", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: installation.link, withDestinationPath: target)
    }

    func testAFreePlaceGetsTheLink() throws {
        XCTAssertEqual(installation.place(), .free)

        XCTAssertEqual(try run(replacing: nil), 0)

        XCTAssertEqual(installation.place(), .installed)
    }

    func testOnlyTheLinkThatWasAgreedOnIsReplaced() throws {
        // Arrange
        try makeLink(to: "/old/Wieldesk.app/Contents/MacOS/wieldesk")
        XCTAssertEqual(installation.place(), .link(to: "/old/Wieldesk.app/Contents/MacOS/wieldesk", isOurs: true))

        // Act
        let another = try run(replacing: "/else")
        let none = try run(replacing: nil)
        let placeBefore = installation.place()
        let agreed = try run(replacing: "/old/Wieldesk.app/Contents/MacOS/wieldesk")

        // Assert
        XCTAssertEqual([another, none, agreed], [CommandInstallation.changedStatus, CommandInstallation.changedStatus, 0])
        XCTAssertNotEqual(placeBefore, .installed)
        XCTAssertEqual(installation.place(), .installed)
    }

    func testAnotherProgramsLinkIsNotOurs() throws {
        try makeLink(to: "/opt/other/wieldesk")

        XCTAssertEqual(installation.place(), .link(to: "/opt/other/wieldesk", isOurs: false))
    }

    func testAFileStaysWhatItIs() throws {
        // Arrange
        try FileManager.default.createDirectory(atPath: folder.path + "/bin", withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: URL(fileURLWithPath: installation.link))

        // Act
        let statuses = [try run(replacing: nil), try run(replacing: "/else")]

        // Assert
        XCTAssertEqual(installation.place(), .occupied)
        XCTAssertEqual(statuses, [CommandInstallation.changedStatus, CommandInstallation.changedStatus])
        XCTAssertEqual(try String(contentsOfFile: installation.link, encoding: .utf8), "keep")
    }

    func testAnAppThatWasNeverMovedIsNotLinked() {
        XCTAssertTrue(CommandInstallation(executable: "/private/var/x/AppTranslocation/1/d/Wieldesk.app/Contents/MacOS/wieldesk").isTranslocated)
        XCTAssertFalse(installation.isTranslocated)
    }

    func testTheScriptIsQuotedForAppleScript() {
        XCTAssertEqual(
            CommandInstallation.asAdministrator("a \"b\" \\c"), "do shell script \"a \\\"b\\\" \\\\c\" with administrator privileges"
        )
    }
}
