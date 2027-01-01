import Foundation
import Yams

public enum RemoteProtocol: String, Codable, CaseIterable, Sendable {
    case vnc

    public var displayName: String {
        switch self {
        case .vnc: "VNC (Screen Sharing)"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .vnc: 5900
        }
    }
}

public struct Connection: Equatable, Sendable {
    public var name: String
    public var `protocol`: RemoteProtocol
    public var host: String
    public var port: Int
    public var username: String

    public init(
        name: String,
        protocol: RemoteProtocol = .vnc,
        host: String,
        port: Int? = nil,
        username: String = ""
    ) {
        self.name = name
        self.protocol = `protocol`
        self.host = host
        self.port = port ?? `protocol`.defaultPort
        self.username = username
    }

    /// The host, with the port if it is not the usual one.
    public var address: String {
        guard port != self.protocol.defaultPort else { return host }
        return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    /// What the Keychain files the password under: the server, so that renaming
    /// the connection keeps it.
    public var keychainAccount: String {
        "\(self.protocol.rawValue)://\(host):\(port)"
    }

    /// - Returns: what is wrong, or nil.
    public var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "The name is empty." }
        if host.isEmpty || host.contains(where: \.isWhitespace) { return "The host is empty or has a space in it." }
        if !(1...65535).contains(port) { return "The port has to be a number from 1 to 65535." }
        return nil
    }
}

extension Connection: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, `protocol`, host, port, username, password
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func refuse(_ reason: String) -> DecodingError {
            .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: reason))
        }
        guard !values.contains(.password) else {
            throw refuse("Passwords do not belong in this file. Remove it; Wieldesk asks and keeps it in the Keychain.")
        }
        let name = try values.decode(String.self, forKey: .name)
        let protocolName = try values.decodeIfPresent(String.self, forKey: .protocol) ?? RemoteProtocol.vnc.rawValue
        guard let known = RemoteProtocol(rawValue: protocolName) else {
            throw refuse("The protocol \"\(protocolName)\" is not supported.")
        }
        self.init(
            name: name,
            protocol: known,
            host: try values.decode(String.self, forKey: .host),
            port: try values.decodeIfPresent(Int.self, forKey: .port),
            username: try values.decodeIfPresent(String.self, forKey: .username) ?? ""
        )
        if let problem { throw refuse(problem) }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(self.protocol.rawValue, forKey: .protocol)
        try values.encode(host, forKey: .host)
        try values.encode(port, forKey: .port)
        if !username.isEmpty { try values.encode(username, forKey: .username) }
    }
}

public struct Configuration: Equatable, Sendable {
    public var releaseShortcut = KeyShortcut.defaultRelease
    public var connections: [Connection] = []

    public init() {}
}

extension Configuration: Codable {
    private enum CodingKeys: String, CodingKey {
        case settings, connections
    }

    private enum SettingsKeys: String, CodingKey {
        case releaseShortcut = "release_shortcut"
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        connections = try values.decodeIfPresent([Connection].self, forKey: .connections) ?? []
        var names: Set<String> = []
        for connection in connections where !names.insert(connection.name).inserted {
            throw DecodingError.dataCorruptedError(
                forKey: .connections,
                in: values,
                debugDescription: "Two connections are named \"\(connection.name)\"."
            )
        }
        guard values.contains(.settings), try !values.decodeNil(forKey: .settings) else { return }
        let settings = try values.nestedContainer(keyedBy: SettingsKeys.self, forKey: .settings)
        if let text = try settings.decodeIfPresent(String.self, forKey: .releaseShortcut) {
            guard let shortcut = KeyShortcut(text) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .releaseShortcut,
                    in: settings,
                    debugDescription: "\"\(text)\" is not a shortcut. Write it like \"\(KeyShortcut.defaultRelease.text)\"."
                )
            }
            releaseShortcut = shortcut
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        var settings = values.nestedContainer(keyedBy: SettingsKeys.self, forKey: .settings)
        try settings.encode(releaseShortcut.text, forKey: .releaseShortcut)
        try values.encode(connections, forKey: .connections)
    }
}

public struct ConfigurationError: LocalizedError, Equatable {
    public let path: String
    public let reason: String

    public var errorDescription: String? {
        "The configuration file cannot be read.\n\(path)\n\(reason)"
    }
}

/// `~/.config/wieldesk/config.yaml`. It may be edited by hand at any time, so
/// it is read again before every change, and never written while it is invalid.
public struct ConfigurationFile {
    public let url: URL

    public static let standard = ConfigurationFile(
        url: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/wieldesk/config.yaml")
    )

    public init(url: URL) {
        self.url = url
    }

    /// - Returns: the defaults if there is no file yet.
    public func load() throws -> Configuration {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return Configuration()
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ConfigurationError(path: url.path, reason: "It is not UTF-8 text.")
        }
        do {
            // An empty file, or one with only comments, has no mapping to decode.
            guard try Yams.compose(yaml: text) != nil else { return Configuration() }
            return try YAMLDecoder().decode(Configuration.self, from: text)
        } catch let error as DecodingError {
            throw ConfigurationError(path: url.path, reason: Self.reason(error))
        } catch let error as YamlError {
            throw ConfigurationError(path: url.path, reason: "\(error)")
        }
    }

    /// Reads the file, applies `change` and writes it back.
    @discardableResult
    public func update(_ change: (inout Configuration) -> Void) throws -> Configuration {
        var configuration = try load()
        change(&configuration)
        let text = try YAMLEncoder().encode(configuration)
        // The file may be a symbolic link into a dotfiles repository: replace
        // what it points to, not the link.
        let target = url.resolvingSymlinksInPath()
        let folder = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = folder.appendingPathComponent(".config.yaml.\(UUID().uuidString)")
        try Data(text.utf8).write(to: partial)
        guard rename(partial.path, target.path) == 0 else {
            let code = errno
            try? FileManager.default.removeItem(at: partial)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        return configuration
    }

    private static func reason(_ error: DecodingError) -> String {
        let context: DecodingError.Context
        var missing: String?
        switch error {
        case .keyNotFound(let key, let found):
            context = found
            missing = "\"\(key.stringValue)\" is missing."
        case .typeMismatch(_, let found), .valueNotFound(_, let found), .dataCorrupted(let found):
            context = found
        @unknown default:
            return "\(error)"
        }
        let place = context.codingPath.map { key in
            key.intValue.map { "item \($0 + 1)" } ?? key.stringValue
        }.joined(separator: " > ")
        // A syntax error arrives wrapped, and the wrapper only says "invalid".
        let text = missing ?? context.underlyingError.map { "\($0)" } ?? context.debugDescription
        return place.isEmpty ? text : "\(place): \(text)"
    }
}
