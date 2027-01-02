import Foundation

/// What the keys of this Mac are on the remote computer, for one connection.
/// Keys that it does not name stay as they are.
public struct KeyMap: Equatable, Sendable {
    public struct Problem: LocalizedError, Equatable {
        public let reason: String
        public var errorDescription: String? { reason }

        public init(reason: String) { self.reason = reason }
    }

    /// A modifier of a combination, of either side if `keyCode` is nil.
    struct Modifier: Equatable, Sendable {
        let family: KeyNames.ModifierFamily
        let keyCode: UInt16?

        func text(isRemote: Bool) -> String {
            let side = keyCode.map { $0 == family.left ? "left_" : "right_" } ?? ""
            return side + (isRemote ? family.remoteName : family.name)
        }
    }

    enum Key: Equatable, Sendable {
        case modifier(Modifier)
        case position(name: String, keyCode: UInt16)
        case character(name: String, Character, keyCode: UInt16)
    }

    /// Modifiers and a key, `command+tab`, or a key alone.
    struct Chord: Equatable, Sendable {
        let modifiers: [Modifier]
        let key: Key
        let isRemote: Bool

        init(_ text: String, isRemote: Bool) throws {
            let names = text.split(separator: "+", omittingEmptySubsequences: false).map(KeyNames.normalized)
            var modifiers: [Modifier] = []
            for name in names.dropLast() {
                guard let found = KeyNames.modifier(name) else {
                    throw Problem(reason: "\"\(name)\" in \"\(text)\" is not a modifier key.")
                }
                guard !modifiers.contains(where: { $0.family == found.family }) else {
                    throw Problem(reason: "\"\(text)\" has the same modifier twice.")
                }
                modifiers.append(Modifier(family: found.family, keyCode: found.keyCode))
            }
            let name = names.last ?? ""
            if let found = KeyNames.modifier(name) {
                guard modifiers.isEmpty else {
                    throw Problem(reason: "\"\(text)\" has to end with a key that is not a modifier.")
                }
                key = .modifier(Modifier(family: found.family, keyCode: found.keyCode))
            } else if let found = KeyNames.characters.first(where: { $0.name == name || String($0.character) == name }) {
                key = .character(name: found.name, found.character, keyCode: found.keyCode)
            } else if let found = (KeyNames.positions + (isRemote ? KeyNames.remoteOnly : [])).first(where: { $0.name == name }) {
                key = .position(name: found.name, keyCode: found.keyCode)
            } else if KeyNames.remoteOnly.contains(where: { $0.name == name }) {
                throw Problem(reason: "\"\(name)\" is not a key of a Mac. It can only be on the remote side.")
            } else {
                throw Problem(reason: "There is no key \"\(name)\". For the names: wieldesk connection keys names")
            }
            let order = KeyNames.modifiers
            self.modifiers = modifiers.sorted { order.firstIndex(of: $0.family)! < order.firstIndex(of: $1.family)! }
            self.isRemote = isRemote
        }

        var text: String {
            let name = switch key {
            case .modifier(let modifier): modifier.text(isRemote: isRemote)
            case .position(let name, _), .character(let name, _, _): name
            }
            return (modifiers.map { $0.text(isRemote: isRemote) } + [name]).joined(separator: "+")
        }

        /// What is pressed for it, the modifiers first.
        /// - Parameter prefersRight: the side where the map leaves it open.
        func remoteKeys(prefersRight: Bool = false) -> [RemoteKey] {
            func code(_ modifier: Modifier, _ right: Bool) -> RemoteKey {
                RemoteKey(keyCode: modifier.keyCode ?? (right ? modifier.family.right : modifier.family.left))
            }
            let last = switch key {
            case .modifier(let modifier): code(modifier, prefersRight)
            case .position(_, let keyCode): RemoteKey(keyCode: keyCode)
            case .character(_, let character, let keyCode): RemoteKey(keyCode: keyCode, text: String(character))
            }
            return modifiers.map { code($0, false) } + [last]
        }

        func matches(_ pressed: RemoteKey) -> Bool {
            switch key {
            case .modifier(let modifier):
                modifier.keyCode.map { $0 == pressed.keyCode }
                    ?? [modifier.family.left, modifier.family.right].contains(pressed.keyCode)
            case .position(_, let keyCode): keyCode == pressed.keyCode
            case .character(_, let character, _): KeyNames.character(of: pressed) == character
            }
        }
    }

    public struct Entry: Equatable, Sendable {
        let source: Chord
        let target: Chord

        public init(from source: String, to target: String) throws {
            self.source = try Chord(source, isRemote: false)
            self.target = try Chord(target, isRemote: true)
        }

        /// - Parameter text: `FROM=TO`.
        public init(_ text: String) throws {
            let sides = text.split(separator: "=", omittingEmptySubsequences: false)
            guard sides.count == 2 else { throw Problem(reason: "\"\(text)\" is not like command+tab=alt+tab.") }
            try self.init(from: String(sides[0]), to: String(sides[1]))
        }

        public var from: String { source.text }
        public var to: String { target.text }
        public var text: String { "\(from)=\(to)" }
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    public init(_ entries: [Entry]) {
        entries.forEach { set($0) }
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// Replaces the entry for the same key, if there is one.
    public mutating func set(_ entry: Entry) {
        if let index = entries.firstIndex(where: { $0.from == entry.from }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
    }

    public mutating func remove(from source: String) throws {
        let name = try Chord(source, isRemote: false).text
        guard let index = entries.firstIndex(where: { $0.from == name }) else {
            throw Problem(reason: "The key map has no entry for \"\(name)\".")
        }
        entries.remove(at: index)
    }

    // MARK: Presets

    public static let presetNames = ["windows"]

    /// - Returns: nil if there is no such preset.
    public static func preset(_ name: String) -> KeyMap? {
        guard name.lowercased() == "windows" else { return nil }
        return KeyMap([
            "eisu=muhenkan", "kana=henkan_ultravnc",
            "left_command=left_control", "right_command=right_control",
            "control=windows", "left_option=windows", "right_option=right_alt",
            "command+tab=alt+tab"
        ].map { try! Entry($0) })
    }

    /// All names, for help and for choosing.
    public static let sourceNames = names(isRemote: false)
    public static let targetNames = names(isRemote: true)

    private static func names(isRemote: Bool) -> [String] {
        let modifiers = KeyNames.modifiers.map { isRemote ? $0.remoteName : $0.name }
        return ["", "left_", "right_"].flatMap { side in modifiers.map { side + $0 } }
            + (isRemote ? KeyNames.remoteOnly.map(\.name) : [])
            + KeyNames.positions.map(\.name) + KeyNames.characters.map(\.name)
    }

    // MARK: Looking up

    /// What the key is on its own.
    func target(of key: RemoteKey) -> Chord? {
        let matches = entries.filter { $0.source.modifiers.isEmpty && $0.source.matches(key) }
        // One that names the side goes before one that does not.
        let sided = matches.first { if case .modifier(let modifier) = $0.source.key { modifier.keyCode != nil } else { false } }
        return (sided ?? matches.first)?.target
    }

    /// The combination that `key` completes, and which of the held modifiers
    /// belong to it. Shift may be held besides: it is passed on, so that the
    /// entry for command+tab is good for going backwards too.
    func combination(_ key: RemoteKey, held: [UInt16]) -> (target: Chord, modifiers: Set<UInt16>)? {
        let heldFamilies = KeyNames.modifiers.filter { held.contains($0.left) || held.contains($0.right) }
        let matches = entries.filter { entry in
            let wanted = entry.source.modifiers
            return !wanted.isEmpty && entry.source.matches(key)
                && wanted.allSatisfy { heldFamilies.contains($0.family) && ($0.keyCode.map(held.contains) ?? true) }
                && heldFamilies.allSatisfy { family in
                    family.bit == ModifierBits.shift || wanted.contains { $0.family == family }
                }
        }
        func rank(_ entry: Entry) -> Int {
            entry.source.modifiers.reduce(0) { $0 + 10 + ($1.keyCode == nil ? 0 : 1) }
        }
        guard let best = matches.max(by: { rank($0) < rank($1) }) else { return nil }
        let codes = best.source.modifiers.flatMap { [$0.family.left, $0.family.right] }
        return (best.target, Set(codes.filter(held.contains)))
    }
}

/// A mapping from key to key, in its order: `command+tab: alt+tab`.
extension KeyMap: Codable {
    private struct Name: CodingKey {
        let stringValue: String
        let intValue: Int?
        init(stringValue: String) { (self.stringValue, intValue) = (stringValue, nil) }
        init(intValue: Int) { (stringValue, self.intValue) = ("\(intValue)", intValue) }
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Name.self)
        for (index, name) in values.allKeys.enumerated() {
            // The names come from the user, so the place is given by its number:
            // errors about the YAML of a command must not show its text.
            func refuse(_ reason: String) -> DecodingError {
                .dataCorrupted(.init(codingPath: decoder.codingPath + [Name(intValue: index)], debugDescription: reason))
            }
            let entry: Entry
            do {
                entry = try Entry(from: name.stringValue, to: try values.decode(String.self, forKey: name))
            } catch let problem as Problem {
                throw refuse(problem.reason)
            } catch {
                throw refuse("The remote key has to be a name.")
            }
            guard !entries.contains(where: { $0.from == entry.from }) else {
                throw refuse("\"\(entry.from)\" is there twice.")
            }
            entries.append(entry)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Name.self)
        for entry in entries { try values.encode(entry.to, forKey: Name(stringValue: entry.from)) }
    }
}
