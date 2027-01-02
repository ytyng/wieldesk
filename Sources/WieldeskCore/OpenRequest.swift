import Foundation

public enum WindowMode: String, Codable, Sendable {
    case fullScreen = "full-screen"
    /// The normal window, as large as the menu bar and the Dock leave room for.
    case maximized
}

/// What the command line tool or a link wants to see.
public struct OpenRequest: Equatable, Codable, Sendable {
    public enum Target: Equatable, Codable, Sendable {
        /// The name of a saved connection, and nothing else.
        case saved(String)
        /// A name, or an address if there is no such name.
        case typed(String)
        case address(RemoteProtocol, ComputerAddress)
    }

    public var target: Target
    public var ssh: SSHServer?
    public var window: WindowMode?

    public init(target: Target, ssh: SSHServer? = nil, window: WindowMode? = nil) {
        self.target = target
        self.ssh = ssh
        self.window = window
    }

    public var needsSavedConnections: Bool {
        if case .address = target { return false }
        return true
    }

    public enum Resolution: Equatable, Sendable {
        case open(Connection)
        /// Only after the user agreed.
        case ask(Connection)
        /// The reason.
        case refuse(String)
    }

    /// - Parameter isLink: whether it comes from a link, which any web page can
    ///   open. Then only a saved connection opens without a question.
    public func resolve(in saved: [Connection], isLink: Bool) -> Resolution {
        switch target {
        case .saved(let name):
            guard let connection = saved.first(where: { $0.name == name }) else {
                return .refuse("There is no saved connection with this name.")
            }
            // A link must not send a saved connection somewhere else.
            guard ssh == nil || !isLink else { return .refuse(LinkError.mixed.reason) }
            return through(connection)
        case .typed(let text):
            if let connection = saved.first(where: { $0.name == text }) { return through(connection) }
            guard !Self.hasPassword(text) else { return .refuse(Self.passwordProblem) }
            guard let address = ComputerAddress(text) else {
                return .refuse("\"\(text)\" is neither a saved connection nor an address like computer.local:5900.")
            }
            let known = match(.vnc, address, in: saved)
                // Without a port, the one that is saved for the host.
                ?? (address.port == nil ? saved.first { isSame($0, .vnc, address) } : nil)
            return known.map(Resolution.open) ?? new(.vnc, address, isLink: isLink)
        case .address(let kind, let address):
            return match(kind, address, in: saved).map(Resolution.open) ?? new(kind, address, isLink: isLink)
        }
    }

    public static let passwordProblem = "A password does not belong on the command line, where other programs can read it. "
        + "Wieldesk asks for it."

    /// - Parameter address: `USER:PASSWORD@HOST`, or an address as it should be.
    static func hasPassword(_ address: some StringProtocol) -> Bool {
        address.lastIndex(of: "@").map { address[..<$0].contains(":") } ?? false
    }

    /// The password was saved for the computer at the end of the other way.
    private func through(_ connection: Connection) -> Resolution {
        guard let ssh, ssh != connection.ssh else { return .open(connection) }
        var changed = connection
        changed.ssh = ssh
        changed.password = nil
        return changed.problem.map(Resolution.refuse) ?? .open(changed)
    }

    private func isSame(_ saved: Connection, _ kind: RemoteProtocol, _ address: ComputerAddress) -> Bool {
        saved.protocol == kind && saved.host == address.host && saved.ssh == ssh
            && (address.user == nil || address.user == saved.username)
    }

    private func match(_ kind: RemoteProtocol, _ address: ComputerAddress, in saved: [Connection]) -> Connection? {
        saved.first { isSame($0, kind, address) && $0.port == address.port ?? kind.defaultPort }
    }

    private func new(_ kind: RemoteProtocol, _ address: ComputerAddress, isLink: Bool) -> Resolution {
        var connection = Connection(
            name: "", protocol: kind, host: address.host, port: address.port, username: address.user ?? "", ssh: ssh
        )
        // With the user: a saved connection may have the address as its name.
        connection.name = address.user.map { "\($0)@\(connection.address)" } ?? connection.address
        if let problem = connection.problem { return .refuse(problem) }
        return isLink ? .ask(connection) : .open(connection)
    }
}

/// Why a link is not followed. Never with the link's own text, which may be a
/// password.
public enum LinkError: Error, Equatable, Sendable {
    case malformed
    case password
    case unknownItem
    case mixed
    case host
    case user
    case port
    case ssh
    case window
    case unsupportedProtocol

    public var reason: String {
        switch self {
        case .malformed: "It is not like wieldesk://connect/NAME or wieldesk://connect?host=HOST."
        case .password: "It has a password in it, which does not belong in a link."
        case .unknownItem: "It has a part that Wieldesk does not know, or one twice."
        case .mixed: "It names a saved connection and another way to connect at the same time."
        case .host: "The host is missing, or has characters that do not belong in one."
        case .user: "The user name is empty, too long, or has characters other than ASCII letters, digits and signs."
        case .port: "The port is not a number from 1 to 65535."
        case .ssh: SSHServer.problem
        case .window: "The window can only be full-screen or maximized."
        case .unsupportedProtocol: "The protocol is not supported."
        }
    }
}

extension OpenRequest {
    /// `wieldesk://connect/NAME[?window=…]`, or
    /// `wieldesk://connect?host=…[&port=…][&user=…][&ssh=…][&protocol=…][&window=…]`.
    public init(link: URL) throws {
        guard link.absoluteString.utf8.count <= 2000,
              let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "wieldesk", parts.host?.lowercased() == "connect" else {
            throw LinkError.malformed
        }
        guard parts.password == nil else { throw LinkError.password }
        guard parts.user == nil, parts.port == nil, parts.fragment == nil else { throw LinkError.malformed }

        var items: [String: String] = [:]
        for item in parts.queryItems ?? [] {
            let name = item.name.lowercased()
            if ["password", "pass", "passwd", "pwd"].contains(name) { throw LinkError.password }
            guard ["host", "port", "user", "ssh", "protocol", "window"].contains(name),
                  items.updateValue(item.value ?? "", forKey: name) == nil else { throw LinkError.unknownItem }
        }
        var window: WindowMode?
        if let text = items.removeValue(forKey: "window") {
            guard let mode = WindowMode(rawValue: text) else { throw LinkError.window }
            window = mode
        }

        let path = parts.percentEncodedPath
        guard ["", "/"].contains(path) else {
            guard let name = path.dropFirst().removingPercentEncoding, !name.isEmpty,
                  !path.dropFirst().contains("/") else { throw LinkError.malformed }
            guard items.isEmpty else { throw LinkError.mixed }
            self.init(target: .saved(name), window: window)
            return
        }
        guard let host = items["host"], ComputerAddress.isPlain(host: host) else { throw LinkError.host }
        guard let kind = RemoteProtocol(rawValue: items["protocol"] ?? RemoteProtocol.vnc.rawValue) else {
            throw LinkError.unsupportedProtocol
        }
        var address = ComputerAddress(host: host)
        if let text = items["port"] {
            guard let port = ComputerAddress.port(text) else { throw LinkError.port }
            address.port = port
        }
        if let user = items["user"] {
            // Spaces, blank letters or stacked accents could write other lines
            // into the question that the user answers.
            guard (1...128).contains(user.utf8.count), user.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else {
                throw LinkError.user
            }
            guard !user.contains(":") else { throw LinkError.password }
            address.user = user
        }
        var ssh: SSHServer?
        if let text = items["ssh"] {
            guard let server = SSHServer(text) else { throw LinkError.ssh }
            ssh = server
        }
        self.init(target: .address(kind, address), ssh: ssh, window: window)
    }
}
