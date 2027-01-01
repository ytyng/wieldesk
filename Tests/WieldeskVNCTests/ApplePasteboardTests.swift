import WieldeskCore
import XCTest
@testable import WieldeskVNC

@MainActor
final class ApplePasteboardTests: XCTestCase {
    private typealias Flavor = FakeRFBServer.Flavor

    private let texts = [
        "日本語のテキスト", "👩‍👩‍👧‍👦🇯🇵", "e\u{301} と か\u{3099}", "一行目\n二行目\r\n\t三行目\n", "a"
    ]
    private let picture = Flavor(
        name: "public.png", tags: ["com.apple.ostype", "PNGf"], data: (0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* $0 >> 3) }
    )

    private func connect() async throws -> (FakeRFBServer, Recorder) {
        let credential = RemoteCredential(username: "user", password: "pässword")
        let server = try FakeRFBServer(security: .apple(username: credential.username, password: credential.password))
        let recorder = Recorder(session: VNCSession(host: "127.0.0.1", port: server.port), credential: credential)
        recorder.session.connect()
        await recorder.wait(seconds: 240) { $0.state != .connecting }
        XCTAssertEqual(recorder.state, .connected)
        _ = server.messages { $0.count >= 2 }
        return (server, recorder)
    }

    /// Proves that the session goes on and the stream is still in step.
    private func assertClipboardWorks(_ server: FakeRFBServer, _ recorder: Recorder, line: UInt = #line) async throws {
        let count = recorder.clipboard.count
        try server.copy([[.text("まだ動く")]])
        await recorder.wait { $0.clipboard.count > count }
        XCTAssertEqual(recorder.clipboard.last, "まだ動く", line: line)
        XCTAssertEqual(recorder.clipboard.count, count + 1, line: line)
        XCTAssertEqual(recorder.state, .connected, line: line)
    }

    // The fake server ends a session in which anything comes before ServerInit.
    func testAsksForNewsFirst() async throws {
        let (server, recorder) = try await connect()

        var viewerInfo = [UInt8](repeating: 0, count: 66)
        viewerInfo[0] = 0x21
        viewerInfo[3] = 62
        viewerInfo[36] = 0x08
        XCTAssertEqual(server.messages { $0.count >= 2 }, [
            .viewerInfo(viewerInfo), .autoPasteboard([0x15, 0, 0, 1, 0, 0, 0, 0])
        ])
        recorder.session.disconnect()
    }

    func testTextGoesToTheMac() async throws {
        // Arrange
        let (server, recorder) = try await connect()

        // Act
        let results = texts.map { recorder.session.sendClipboard($0) }
        func pasteboards(_ messages: [FakeRFBServer.Message]) -> [FakeRFBServer.Message] {
            messages.filter { if case .pasteboard = $0 { true } else { false } }
        }
        let messages = pasteboards(server.messages { pasteboards($0).count >= texts.count })

        // Assert
        XCTAssertEqual(results, texts.map { _ in .sent })
        XCTAssertEqual(messages, texts.map { .pasteboard([[Flavor(name: "public.utf8-plain-text", data: Array($0.utf8))]]) })
        recorder.session.disconnect()
    }

    func testAnEmptyTextClearsThePasteboardOfTheMac() async throws {
        let (server, recorder) = try await connect()

        _ = recorder.session.sendClipboard("")

        XCTAssertEqual(server.messages { $0.count >= 3 }[2], .pasteboard([[]]))
        recorder.session.disconnect()
    }

    func testTextComesFromTheMac() async throws {
        // Arrange
        let (server, recorder) = try await connect()

        // Act
        for (index, text) in texts.enumerated() {
            try server.copy([[picture, .text(text)]])
            await recorder.wait { $0.clipboard.count > index }
        }

        // Assert
        XCTAssertEqual(recorder.clipboard.map { Array($0.utf8) }, texts.map { Array($0.utf8) })
        XCTAssertEqual(server.messages { _ in true }.dropFirst(2).prefix(2), [.fetch(onlyNames: true), .fetch(onlyNames: false)])
        recorder.session.disconnect()
    }

    func testTheTextsOfSeveralItemsAreJoined() async throws {
        let (server, recorder) = try await connect()

        try server.copy([[.text("一"), picture], [picture], [.text("二")]])
        await recorder.wait { !$0.clipboard.isEmpty }

        XCTAssertEqual(recorder.clipboard, ["一\n二"])
        recorder.session.disconnect()
    }

    func testWhatWasSentDoesNotComeBack() async throws {
        // Arrange
        let (server, recorder) = try await connect()

        // Act: the fake server reports its own change, as a Mac does.
        _ = recorder.session.sendClipboard("送った")
        _ = server.messages { $0.last == .fetch(onlyNames: false) }

        // Assert
        try await assertClipboardWorks(server, recorder)
        try server.copy([[.text("送った")]])
        await recorder.wait { $0.clipboard.count > 1 }
        XCTAssertEqual(recorder.clipboard, ["まだ動く", "送った"], "copied there later, it is news")
        recorder.session.disconnect()
    }

    func testOnlyNamesAreFetchedWithoutATextOrOfASecret() async throws {
        // Arrange
        let (server, recorder) = try await connect()
        let secrets = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"].map { Flavor(name: $0) }

        // Act
        for items in [[[picture]], [], [[]], [[.text("hunter2"), secrets[0]]], [[secrets[1], .text("hunter2")]]] as [[[Flavor]]] {
            let count = server.messages { _ in true }.count
            try server.copy(items)
            _ = server.messages { $0.count > count }
        }

        // Assert
        XCTAssertEqual(server.messages { _ in true }.dropFirst(2), Array(repeating: .fetch(onlyNames: true), count: 5)[...])
        try await assertClipboardWorks(server, recorder)
        recorder.session.disconnect()
    }

    func testASecretThatComesUnaskedIsDropped() async throws {
        let (server, recorder) = try await connect()

        try server.sendPasteboard(
            archive: FakeRFBServer.archive([[.text("hunter2"), Flavor(name: "org.nspasteboard.ConcealedType")]])
        )

        try await assertClipboardWorks(server, recorder)
        XCTAssertEqual(recorder.clipboard, ["まだ動く"])
        recorder.session.disconnect()
    }

    func testTheSizeLimitHoldsBothWays() async throws {
        // Arrange
        let (server, recorder) = try await connect()
        let limit = ApplePasteboard.maximumTextLength
        let largest = String(repeating: "a", count: limit)

        // Act
        let result = recorder.session.sendClipboard(largest + "a")
        try server.copy([[.text(largest + "a")]])
        await recorder.wait { $0.refusedClipboards > 0 }
        try server.copy([[.text(largest)]])
        await recorder.wait { !$0.clipboard.isEmpty }

        // Assert
        XCTAssertEqual(result, .tooLarge)
        XCTAssertEqual(recorder.refusedClipboards, 1)
        XCTAssertEqual(recorder.clipboard.map(\.utf8.count), [limit])
        try await assertClipboardWorks(server, recorder)
        recorder.session.disconnect()
    }

    func testABrokenArchiveCostsOnlyItself() async throws {
        // Arrange
        let (server, recorder) = try await connect()
        let good = FakeRFBServer.archive([[.text("nie")]])
        let bomb = [UInt8](repeating: 0, count: 50_000_000)

        // Act
        try server.sendPasteboard(archive: Array(good.dropLast()))
        try server.sendPasteboard(archive: good, compressed: Array(FakeRFBServer.deflated(good).prefix(12)))
        try server.sendPasteboard(archive: good, compressed: [1, 2, 3, 4, 5, 6, 7, 8])
        try server.sendPasteboard(archive: good, compressed: [])
        try server.sendPasteboard(archive: good, length: good.count - 1)
        try server.sendPasteboard(archive: good, length: 200 << 20)
        try server.sendPasteboard(archive: bomb, length: 1000)
        try server.sendPasteboard(archive: FakeRFBServer.archive([[Flavor(name: "public.utf8-plain-text", data: [0xFF, 0xFE])]]))

        // Assert
        try await assertClipboardWorks(server, recorder)
        XCTAssertEqual(recorder.clipboard, ["まだ動く"])
        recorder.session.disconnect()
    }

    func testOtherStatusMessagesAreSteppedOver() async throws {
        // Arrange
        let (server, recorder) = try await connect()

        // Act
        for command in (0...20).filter({ $0 != 2 }) + [255] {
            try server.sendStatus([0, 1, 0, UInt8(command)])
        }
        for length in [0, 1, 3, 40, 3000] {
            try server.sendStatus([UInt8](repeating: 0x1F, count: length))
        }

        // Assert
        try await assertClipboardWorks(server, recorder)
        XCTAssertEqual(server.messages { _ in true }.count, 4)
        recorder.session.disconnect()
    }

    func testAMacsCutTextIsNotUsed() async throws {
        let (server, recorder) = try await connect()

        try server.sendCutText([0x41])

        try await assertClipboardWorks(server, recorder)
        XCTAssertEqual(recorder.clipboard, ["まだ動く"])
        recorder.session.disconnect()
    }

    func testOtherServersHaveNoSuchMessages() async throws {
        // Arrange
        let server = try FakeRFBServer(security: .none)
        let recorder = Recorder(session: VNCSession(host: "127.0.0.1", port: server.port), credential: nil)
        recorder.session.connect()
        await recorder.wait { $0.state != .connecting }

        // Act
        try server.sendStatus([0, 1, 0, 2])
        await recorder.wait { $0.state != .connected }

        // Assert
        guard case .disconnected(let failure?) = recorder.state else {
            return XCTFail("\(String(describing: recorder.state))")
        }
        XCTAssertEqual(failure.kind, .unsupported)
        XCTAssertEqual(server.messages { _ in true }, [])
    }
}

final class PasteboardArchiveTests: XCTestCase {
    func testAnArchiveMayComeInPiecesOfAnySize() throws {
        // Arrange
        let archive = FakeRFBServer.archive([[], [.init(name: "x", tags: ["", "b"]), .text("日本"), .init(name: "")]])

        for size in 1...archive.count {
            // Act
            var reader = PasteboardArchive.Reader(maximumTextLength: 6)
            for start in stride(from: 0, to: archive.count, by: size) {
                XCTAssertEqual(reader.isComplete, [0, 4].contains(start))
                try reader.read(archive[start..<min(start + size, archive.count)])
            }

            // Assert
            XCTAssertTrue(reader.isComplete)
            XCTAssertEqual(String(data: reader.text, encoding: .utf8), "日本")
        }
    }

    func testCountsNoPasteboardHasAreRefused() {
        let huge: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF]
        let one: [UInt8] = [0, 0, 0, 1]
        let zero: [UInt8] = [0, 0, 0, 0]
        let manyItems = Array(repeating: zero, count: 2000).flatMap { $0 }

        for archive in [huge, one + huge, one + one + [0x61] + zero + huge, manyItems] {
            var reader = PasteboardArchive.Reader(maximumTextLength: 100)
            XCTAssertThrowsError(try reader.read(archive[...]), "\(archive.prefix(20))")
        }
    }

    func testAHugeLengthIsOnlyAnArchiveThatNeverEnds() throws {
        // Arrange: a text that claims 4 GB.
        var archive = FakeRFBServer.archive([[.text("abc")]])
        archive.replaceSubrange(archive.count - 7..<archive.count - 3, with: [0xFF, 0xFF, 0xFF, 0xFF])
        var reader = PasteboardArchive.Reader(maximumTextLength: 100)

        // Act
        try reader.read(archive[...])

        // Assert
        XCTAssertTrue(reader.isTooLarge)
        XCTAssertFalse(reader.isComplete)
        XCTAssertTrue(reader.text.isEmpty)
    }
}
