import Foundation
import Yams

/// The YAML `config_override_command` prints. What it has replaces the same
/// part of the configuration file, and only here may a connection have a
/// password.
public struct ConfigurationOverride: Equatable, Sendable {
    public let yaml: String
    public let connections: [Connection]?
    private let releaseShortcut: KeyShortcut?

    /// - Parameter source: names the origin in errors.
    public init(yaml: String, source: String) throws {
        func refuse(_ reason: String) -> ConfigurationError {
            ConfigurationError(path: source, reason: reason, isFile: false)
        }
        self.yaml = yaml
        do {
            guard let node = try Yams.compose(yaml: yaml) else {
                connections = nil
                releaseShortcut = nil
                return
            }
            guard let mapping = node.mapping else { throw refuse("It is not a YAML mapping with \"connections\".") }
            let values = try YAMLDecoder().decode(
                Configuration.self, from: yaml, userInfo: [.allowsPasswords: true]
            )
            connections = mapping["connections"] == nil ? nil : values.connections
            releaseShortcut = mapping["settings"]?.mapping?["release_shortcut"] == nil ? nil : values.releaseShortcut
        } catch let error as DecodingError {
            throw refuse(ConfigurationFile.reason(error, showsText: false))
        } catch let error as YamlError {
            throw refuse(ConfigurationFile.reason(error, showsText: false))
        }
    }

    public func applied(to configuration: Configuration) -> Configuration {
        var result = configuration
        if let connections { result.connections = connections }
        if let releaseShortcut { result.releaseShortcut = releaseShortcut }
        return result
    }

    /// The YAML with other connections. Everything else in it stays, except
    /// comments.
    public func yaml(replacing connections: [Connection]) throws -> String {
        let encoded = try YAMLEncoder().encode(
            ["connections": connections], userInfo: [.allowsPasswords: true]
        )
        var mapping = try Yams.compose(yaml: yaml)?.mapping ?? Node.Mapping([])
        mapping["connections"] = try Yams.compose(yaml: encoded)?.mapping?["connections"]
        return try Yams.serialize(node: .mapping(mapping), allowUnicode: true)
    }
}
