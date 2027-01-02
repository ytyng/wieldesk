import Foundation

/// `[user@]host[:port]`, with brackets around an IPv6 address that has a port.
public struct ComputerAddress: Equatable, Codable, Sendable {
    public var user: String?
    public var host: String
    public var port: Int?

    public init(user: String? = nil, host: String, port: Int? = nil) {
        self.user = user
        self.host = host
        self.port = port
    }

    /// - Returns: nil if the text is no address.
    public init?(_ text: String) {
        var rest = text[...]
        // A name in a directory may have an @ of its own.
        if let at = text.lastIndex(of: "@") {
            user = String(text[..<at])
            rest = text[text.index(after: at)...]
            if user?.isEmpty == true { return nil }
        }
        var digits: Substring?
        // More than one colon is an IPv6 address without a port.
        if rest.hasPrefix("[") {
            guard let end = rest.firstIndex(of: "]") else { return nil }
            host = String(rest[rest.index(after: rest.startIndex)..<end])
            let tail = rest[rest.index(after: end)...]
            guard tail.isEmpty || tail.hasPrefix(":") else { return nil }
            digits = tail.isEmpty ? nil : tail.dropFirst()
        } else if let colon = rest.firstIndex(of: ":"), rest.lastIndex(of: ":") == colon {
            host = String(rest[..<colon])
            digits = rest[rest.index(after: colon)...]
        } else {
            host = String(rest)
        }
        if let digits {
            guard let number = Self.port(digits) else { return nil }
            port = number
        }
        guard !host.isEmpty, text.unicodeScalars.allSatisfy(Self.isVisible), !host.contains(where: \.isWhitespace) else {
            return nil
        }
    }

    public var text: String {
        let place = port.map { host.contains(":") ? "[\(host)]:\($0)" : "\(host):\($0)" } ?? host
        return user.map { "\($0)@\(place)" } ?? place
    }

    /// - Returns: nil unless it is digits only, from 1 to 65535.
    static func port(_ digits: some StringProtocol) -> Int? {
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(digits),
              (1...65535).contains(number) else { return nil }
        return number
    }

    /// Whether a host is safe as an argument of a command and cannot pretend to
    /// be another one: an ASCII name or an IP address.
    static func isPlain(host: String) -> Bool {
        if host.contains(":") {
            // `inet_pton` also takes the name of a network interface after a %.
            guard host.utf8.allSatisfy({ isPlain($0, or: ":.") }) else { return false }
            var address = in6_addr()
            return inet_pton(AF_INET6, host, &address) == 1
        }
        return (1...253).contains(host.utf8.count) && !host.hasPrefix("-") && host.utf8.allSatisfy { isPlain($0, or: "._-") }
    }

    static func isPlain(_ byte: UInt8, or others: StaticString) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"): true
        default: others.withUTF8Buffer { $0.contains(byte) }
        }
    }

    /// Neither a control character nor one that changes how others look.
    static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: false
        default: true
        }
    }
}
