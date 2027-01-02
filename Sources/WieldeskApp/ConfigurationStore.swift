import Foundation
import WieldeskCore

/// The configuration in use: the file, with the YAML of
/// `config_override_command` over it. That YAML has passwords in it, so it is
/// only ever in memory.
@MainActor
final class ConfigurationStore {
    private enum External {
        case fetching
        case fetched(ConfigurationOverride)
        case failed(String)
    }

    let file: ConfigurationFile
    var onChange: (() -> Void)?

    private(set) var configuration = Configuration()
    /// Why there are no connections, or nil.
    private(set) var problem: String?
    private(set) var isSaving = false
    private var command: String?
    private var external: External?
    private var waiting: [() -> Void] = []

    init(file: ConfigurationFile) {
        self.file = file
    }

    /// Whether the connections come from `config_override_command`.
    var isExternal: Bool { command != nil }

    var isFetching: Bool {
        if case .fetching = external { return true }
        return false
    }

    var canEdit: Bool {
        !isSaving && !isFetching && problem == nil && (!isExternal || configuration.overrideWriteCommand != nil)
    }

    /// Reads the file again. The command runs only if it is another one than
    /// before, or if asked to: with 1Password it may want a fingerprint.
    func reload(fetchesAgain: Bool = false) {
        guard !isSaving else { return }
        do {
            let local = try file.load()
            if local.overrideCommand != command {
                command = local.overrideCommand
                external = nil
            }
            if let command, external == nil || (fetchesAgain && !isFetching) { fetch(command) }
            apply(to: local)
        } catch {
            configuration = Configuration()
            problem = error.localizedDescription
        }
        changed()
    }

    /// Runs `body` once the connections are known, or cannot be.
    func whenLoaded(_ body: @escaping () -> Void) {
        waiting.append(body)
        changed()
    }

    private func changed() {
        onChange?()
        guard !isFetching else { return }
        let ready = waiting
        waiting = []
        ready.forEach { $0() }
    }

    private func apply(to local: Configuration) {
        configuration = local
        problem = nil
        switch external {
        case .fetched(let override): configuration = override.applied(to: local)
        case .failed(let reason):
            configuration.connections = []
            problem = reason
        case .fetching: configuration.connections = []
        case nil: break
        }
    }

    private func fetch(_ command: String) {
        external = .fetching
        Task {
            let result: External
            do {
                result = .fetched(try await Self.read(command))
            } catch {
                result = .failed(error.localizedDescription)
            }
            // The file may name another command by now.
            guard command == self.command else { return }
            external = result
            reload()
        }
    }

    private nonisolated static func read(_ command: String) async throws -> ConfigurationOverride {
        let data = try await run(command, input: nil)
        guard let yaml = String(data: data, encoding: .utf8) else {
            throw SettingCommandError(reason: "This command did not print UTF-8 text: \(command)")
        }
        return try ConfigurationOverride(yaml: yaml, source: command)
    }

    /// The command blocks for as long as a prompt is open, which is too long for
    /// a thread of Swift's own pool.
    private nonisolated static func run(_ command: String, input: Data?) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(with: Result { try SettingCommand.run(command, input: input) })
            }
        }
    }

    // MARK: Changing the connections

    /// - Returns: what went wrong, or nil.
    func update(_ change: (inout [Connection]) -> Void) async -> String? {
        guard canEdit else {
            if isExternal, problem == nil, configuration.overrideWriteCommand == nil {
                return "The connections are read-only without config_override_write_command."
            }
            return "The connections cannot be changed now."
        }
        do {
            if let command, let writeCommand = configuration.overrideWriteCommand, case .fetched(let old) = external {
                isSaving = true
                changed()
                try await store(change, old: old, command: command, writeCommand: writeCommand)
            } else {
                try file.update { change(&$0.connections) }
            }
        } catch {
            reloadAfterSaving()
            return error.localizedDescription
        }
        reloadAfterSaving()
        return nil
    }

    /// - Parameter change: gets the map as it is stored at that moment.
    /// - Returns: what went wrong, or nil.
    func updateKeyMap(of name: String, _ change: (KeyMap) throws -> KeyMap) async -> String? {
        reload()
        // A change that is refused must not run the commands.
        if let current = configuration.connections.first(where: { $0.name == name }) {
            do { _ = try change(current.keyMap) } catch { return error.localizedDescription }
        }
        var refusal: String?
        let problem = await update { connections in
            guard let index = connections.firstIndex(where: { $0.name == name }) else {
                refusal = "There is no saved connection \"\(name)\" any more."
                return
            }
            do {
                connections[index].keyMap = try change(connections[index].keyMap)
            } catch {
                refusal = error.localizedDescription
            }
        }
        return problem ?? refusal
    }

    private func reloadAfterSaving() {
        isSaving = false
        reload()
    }

    private func store(
        _ change: (inout [Connection]) -> Void, old: ConfigurationOverride, command: String, writeCommand: String
    ) async throws {
        var connections = configuration.connections
        change(&connections)
        let current = try await Self.read(command)
        guard current == old else {
            external = .fetched(current)
            throw SettingCommandError(
                reason: "The stored connections were changed somewhere else. They have been read again; nothing was saved."
            )
        }
        _ = try await Self.run(writeCommand, input: Data(try current.yaml(replacing: connections).utf8))
        // A command that stores it somewhere else would look like a success.
        let stored = try await Self.read(command)
        external = .fetched(stored)
        guard stored.connections == connections else {
            throw SettingCommandError(
                reason: "config_override_write_command ran, but config_override_command does not print the change."
            )
        }
    }
}
