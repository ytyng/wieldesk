import Foundation
import RoyalVNCKit

/// The clipboard of a Mac. Its Screen Sharing ignores the cut text messages of
/// the protocol and has its own, which Apple does not document: the Mac says
/// that its pasteboard changed, and the viewer fetches it. They work on a
/// connection that is otherwise plain RFB 3.8.
final class ApplePasteboard: Sendable {
    enum Received: Equatable, Sendable {
        case text(String)
        /// There is a text, but it is over the limit.
        case tooLarge
    }

    static let maximumTextLength = 4 << 20
    /// Apple's own limit for both sizes of an archive.
    private static let maximumArchiveLength = 100 << 20

    private enum MessageType {
        static let fetch: UInt8 = 0x0B
        static let status: UInt8 = 0x14
        static let autoPasteboard: UInt8 = 0x15
        static let pasteboard: UInt8 = 0x1F
        static let viewerInfo: UInt8 = 0x21
    }

    private let send: @Sendable (Data) -> Void
    private let receive: @Sendable (Received) -> Void

    init(send: @escaping @Sendable (Data) -> Void, receive: @escaping @Sendable (Received) -> Void) {
        self.send = send
        self.receive = receive
    }

    // MARK: To the Mac

    /// Asks to be told when the pasteboard changes. Not before the server's
    /// ServerInit: the Mac closes the connection.
    func start() {
        send(Self.viewerInfo + Data([MessageType.autoPasteboard, 0, 0, 1, 0, 0, 0, 0]))
    }

    /// The Mac sends its status messages only to a viewer that lists them, and
    /// nothing else is listed, because nothing else could be read.
    ///
    /// The version fields stay zero on purpose. By them the Mac decides how to
    /// read keys, and zero is what it assumes of a viewer that sends no
    /// ViewerInfo: the way `KeySymbols` is made for.
    static let viewerInfo: Data = {
        var message = Data(count: 66)
        message[0] = MessageType.viewerInfo
        message[3] = 62 // the length of the rest
        let bitmap = 34
        message[bitmap + Int(MessageType.status) / 8] = 0x80 >> (MessageType.status % 8)
        return message
    }()

    private static func fetch(onlyNames: Bool) -> Data {
        Data([MessageType.fetch, onlyNames ? 1 : 0, 0, 0, 0, 0, 0, 0])
    }

    /// - Returns: nil if the text is over the limit.
    static func message(text: String) -> Data? {
        guard text.utf8.count <= maximumTextLength else { return nil }
        let archive = PasteboardArchive.make(text: text)
        // The Mac ignores a stream that is closed with a final block.
        guard let compressed = Zlib.syncFlushed(archive) else { return nil }
        return Data([MessageType.pasteboard, 0, 0, 0, 0, 0, 0, 0])
            + PasteboardArchive.bigEndian(UInt32(archive.count))
            + PasteboardArchive.bigEndian(UInt32(compressed.count))
            + compressed
    }

    // MARK: From the Mac

    /// Reads one message whole, whatever is in it. Only a failing connection
    /// throws: a pasteboard that makes no sense costs the clipboard, not the
    /// session.
    /// - Returns: false if the type is none of these.
    func handle(type: UInt8, _ reader: VNCMessageReader) async throws -> Bool {
        switch type {
        case MessageType.status: try await readStatus(reader)
        case MessageType.pasteboard: try await readPasteboard(reader)
        default: return false
        }
        return true
    }

    private func readStatus(_ reader: VNCMessageReader) async throws {
        let header = try await reader.read(3)
        let body = try await reader.read(Self.number(header, at: 1, count: 2))
        guard body.count >= 4, Self.number(body, at: 2, count: 2) == 2 else { return }
        // The names first: everything would come with the text, pictures too.
        send(Self.fetch(onlyNames: true))
    }

    private func readPasteboard(_ reader: VNCMessageReader) async throws {
        let header = try await reader.read(15)
        let isPromise = header[header.startIndex + 1] & 1 != 0
        let length = Self.number(header, at: 7, count: 4)
        let compressedLength = Self.number(header, at: 11, count: 4)

        var archive = PasteboardArchive.Reader(maximumTextLength: Self.maximumTextLength)
        // Nil once the archive turned out to be unusable.
        var inflater = length <= Self.maximumArchiveLength && compressedLength <= Self.maximumArchiveLength
            ? try? Zlib.Inflater(limit: length) : nil
        var left = compressedLength
        while left > 0 {
            let part = try await reader.readSome(upTo: min(left, 1 << 16))
            left -= part.count
            do {
                try inflater?.inflate(part) { try archive.read($0) }
            } catch {
                inflater = nil
            }
        }
        guard inflater != nil, archive.isComplete, archive.hasText, !archive.isPrivate else { return }
        if isPromise {
            send(Self.fetch(onlyNames: false))
        } else if archive.isTooLarge {
            receive(.tooLarge)
        } else if !archive.text.isEmpty, let text = String(data: archive.text, encoding: .utf8) {
            receive(.text(text))
        }
    }

    private static func number(_ data: Data, at offset: Int, count: Int) -> Int {
        data.dropFirst(offset).prefix(count).reduce(0) { $0 << 8 | Int($1) }
    }
}
