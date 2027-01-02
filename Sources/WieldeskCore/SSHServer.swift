/// The computer an SSH tunnel goes through, as `ssh` knows it: also a name from
/// `~/.ssh/config`.
public struct SSHServer: Equatable, Sendable {
    public let address: ComputerAddress

    /// Strict, because the parts become arguments of `ssh`, which puts them into
    /// commands of its configuration.
    /// - Returns: nil if the text is not `[user@]host[:port]`, or has characters
    ///   that could mean something else there.
    public init?(_ text: String) {
        guard let address = ComputerAddress(text), ComputerAddress.isPlain(host: address.host) else { return nil }
        if let user = address.user {
            guard !user.hasPrefix("-"), user.utf8.count <= 128,
                  user.utf8.allSatisfy({ ComputerAddress.isPlain($0, or: "._+@-") }) else { return nil }
        }
        self.address = address
    }

    public var text: String { address.text }

    public static let problem = "The SSH server has to be like user@host:22. "
        + "Only letters, digits, dots, dashes and underscores are possible; the user and the port are optional."
}

extension SSHServer: Codable {
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let server = SSHServer(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: Self.problem))
        }
        self = server
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(text)
    }
}
