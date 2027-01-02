import Foundation

/// What the command line tool asks the app for. Links cannot: they only make an
/// `OpenRequest`.
public enum AppCommand: Equatable, Codable, Sendable {
    case open(OpenRequest)
    case keyMap(KeyMapRequest)

    /// Whether the connections may have to be fetched or stored first.
    var isSlow: Bool {
        if case .keyMap = self { return true }
        return false
    }
}

public struct AppAnswer: Equatable, Codable, Sendable {
    /// What is wrong, or nil.
    public var problem: String?
    /// For the command's standard output.
    public var output: String?

    public init(problem: String? = nil, output: String? = nil) {
        self.problem = problem
        self.output = output
    }
}

/// `wieldesk connection keys …`
public struct KeyMapRequest: Equatable, Codable, Sendable {
    public enum Action: Equatable, Codable, Sendable {
        case show
        /// Entries as `FROM=TO`.
        case set([String])
        case remove([String])
        /// Replaces the whole map.
        case preset(String)
        case clear
    }

    /// The name of a saved connection.
    public let connection: String
    public let action: Action

    public init(connection: String, action: Action) {
        self.connection = connection
        self.action = action
    }

    public var changesMap: Bool { action != .show }

    /// - Throws: `KeyMap.Problem`. Then nothing of the request counts.
    public func applied(to map: KeyMap) throws -> KeyMap {
        var map = map
        switch action {
        case .show: break
        case .set(let entries): try entries.forEach { map.set(try KeyMap.Entry($0)) }
        case .remove(let sources): try sources.forEach { try map.remove(from: $0) }
        case .preset(let name):
            guard let preset = KeyMap.preset(name) else {
                throw KeyMap.Problem(reason: "There is no preset \"\(name)\". There is: \(KeyMap.presetNames.joined(separator: ", "))")
            }
            map = preset
        case .clear: map = KeyMap()
        }
        return map
    }
}
