import CommonCrypto
import Foundation

/// A minimal RFB server on the loopback interface, for one client. It is
/// written against the protocol and shares no code with RoyalVNCKit, so that a
/// mistake there is not repeated here.
final class FakeRFBServer: @unchecked Sendable {
    enum Security {
        case none
        /// Type 30, Diffie-Hellman with a 4096-bit modulus, as a Mac offers it.
        case apple(username: String, password: String)
    }

    enum Message: Equatable {
        case key(symbol: UInt32, isDown: Bool)
        case pointer(buttons: UInt8, x: Int, y: Int)
        case cutText([UInt8])
    }

    struct Failure: Error { let reason: String }

    static let width = 8
    static let height = 4
    /// Blue, green, red, and a byte without meaning.
    static let pixel: [UInt8] = [0x10, 0x20, 0x30, 0x00]

    let port: Int
    private let listener: Int32
    private let security: Security
    private let condition = NSCondition()
    private var received: [Message] = []
    private var client: Int32 = -1
    private var hasFinished = false

    /// A port that nothing listens on.
    static func unusedPort() throws -> Int {
        let (listener, port) = try listen()
        close(listener)
        return port
    }

    init(security: Security) throws {
        self.security = security
        (listener, port) = try Self.listen()
        Thread.detachNewThread { [self] in
            try? serve()
            finish()
        }
    }

    private static func listen() throws -> (listener: Int32, port: Int) {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let isListening = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listener, $0, length) == 0 && Darwin.listen(listener, 1) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        guard isListening else {
            throw Failure(reason: "cannot listen: \(String(cString: strerror(errno)))")
        }
        return (listener, Int(UInt16(bigEndian: address.sin_port)))
    }

    deinit {
        close(listener)
    }

    func closeClient() {
        shutdown(client, SHUT_RDWR)
    }

    func sendCutText(_ bytes: [UInt8]) throws {
        try write([3, 0, 0, 0] + Self.bytes(UInt32(bytes.count)) + bytes)
    }

    /// Waits until `isDone` holds for the messages so far, and returns them.
    func messages(until isDone: ([Message]) -> Bool) -> [Message] {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date(timeIntervalSinceNow: 10)
        while !isDone(received), !hasFinished, condition.wait(until: deadline) {}
        return received
    }

    private func finish() {
        condition.lock()
        hasFinished = true
        condition.broadcast()
        condition.unlock()
        close(client)
    }

    private func serve() throws {
        client = accept(listener, nil, nil)
        var on: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        switch security {
        case .none:
            try write(Array("RFB 003.008\n".utf8))
            guard try read(12) == Array("RFB 003.008\n".utf8) else { throw Failure(reason: "version") }
            try write([1, 1])
            guard try read(1) == [1] else { throw Failure(reason: "security type") }
            try write(Self.bytes(UInt32(0)))
        case .apple(let username, let password):
            try write(Array("RFB 003.889\n".utf8))
            guard try read(12) == Array("RFB 003.008\n".utf8) else { throw Failure(reason: "version") }
            try write([4, 30, 33, 36, 35])
            guard try read(1) == [30] else { throw Failure(reason: "security type") }
            guard try authenticate(username: username, password: password) else {
                let reason = Array("Authentication failed".utf8)
                try write(Self.bytes(UInt32(1)) + Self.bytes(UInt32(reason.count)) + reason)
                return
            }
            try write(Self.bytes(UInt32(0)))
        }
        _ = try read(1)
        try write(Self.bytes(UInt16(Self.width)) + Self.bytes(UInt16(Self.height)))
        try write([32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0])
        try write(Self.bytes(UInt32(4)) + Array("fake".utf8))
        try receiveMessages()
    }

    /// The server's private key is 1, so its public key is the generator and the
    /// shared secret is the client's public key: no big numbers needed here.
    private func authenticate(username: String, password: String) throws -> Bool {
        let length = 512
        var modulus = (0..<length).map { UInt8(truncatingIfNeeded: $0 &* 167 &+ 13) }
        modulus[0] |= 0x80
        modulus[length - 1] |= 1
        let publicKey = [UInt8](repeating: 0, count: length - 1) + [2]
        try write([0, 2] + Self.bytes(UInt16(length)) + modulus + publicKey)
        let encrypted = try read(128)
        let secret = try read(length)

        var key = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        CC_MD5(secret, CC_LONG(secret.count), &key)
        var credentials = [UInt8](repeating: 0, count: 128)
        var count = 0
        CCCrypt(
            CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
            key, key.count, nil, encrypted, encrypted.count, &credentials, credentials.count, &count
        )
        func text(_ bytes: ArraySlice<UInt8>) -> String {
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return text(credentials[..<64]) == username && text(credentials[64...]) == password
    }

    private func receiveMessages() throws {
        var hasSentScreen = false
        while true {
            switch try read(1)[0] {
            case 0: _ = try read(19)
            case 2:
                let header = try read(3)
                _ = try read(4 * (Int(header[1]) << 8 | Int(header[2])))
            case 3:
                _ = try read(9)
                guard !hasSentScreen else { continue }
                hasSentScreen = true
                let size = Self.bytes(UInt16(Self.width)) + Self.bytes(UInt16(Self.height))
                let pixels = (0..<Self.width * Self.height).flatMap { _ in Self.pixel }
                try write([0, 0, 0, 1, 0, 0, 0, 0] + size + Self.bytes(UInt32(0)) + pixels)
            case 4:
                let body = try read(7)
                add(.key(symbol: Self.number(body[3...]), isDown: body[0] != 0))
            case 5:
                let body = try read(5)
                add(.pointer(buttons: body[0], x: Int(Self.number(body[1...2])), y: Int(Self.number(body[3...4]))))
            case 6:
                let header = try read(7)
                add(.cutText(try read(Int(Self.number(header[3...])))))
            case let type: throw Failure(reason: "message type \(type)")
            }
        }
    }

    private func add(_ message: Message) {
        condition.lock()
        received.append(message)
        condition.broadcast()
        condition.unlock()
    }

    private func read(_ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        var done = 0
        while done < count {
            let size = bytes.withUnsafeMutableBytes { recv(client, $0.baseAddress! + done, count - done, 0) }
            guard size > 0 else { throw Failure(reason: "closed") }
            done += size
        }
        return bytes
    }

    private func write(_ bytes: [UInt8]) throws {
        var done = 0
        while done < bytes.count {
            let size = bytes.withUnsafeBytes { Darwin.send(client, $0.baseAddress! + done, bytes.count - done, 0) }
            guard size > 0 else { throw Failure(reason: "closed") }
            done += size
        }
    }

    private static func bytes<T: FixedWidthInteger>(_ number: T) -> [UInt8] {
        withUnsafeBytes(of: number.bigEndian) { Array($0) }
    }

    private static func number(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }
}
