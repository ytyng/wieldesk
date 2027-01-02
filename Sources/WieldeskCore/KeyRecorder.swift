/// Finds the name of a key, or of a combination, from pressing it.
public struct KeyRecorder {
    private var held: [UInt16] = []
    private var hasSeveral = false

    public init() {}

    /// A modifier went down or up. Alone it counts when it goes up, because
    /// until then it may belong to a combination.
    /// - Returns: its name with the side, once it is complete.
    public mutating func modifier(keyCode: UInt16, flags: UInt) -> String? {
        guard let modifier = ModifierKey.with(keyCode: keyCode) else { return name(of: RemoteKey(keyCode: keyCode)) }
        guard !held.contains(keyCode) else {
            held.removeAll { $0 == keyCode }
            let isAlone = held.isEmpty && !hasSeveral
            if held.isEmpty { hasSeveral = false }
            return isAlone ? name(of: RemoteKey(keyCode: keyCode)) : nil
        }
        guard flags & modifier.bit != 0 else { return nil }
        held.append(keyCode)
        if held.count > 1 { hasSeveral = true }
        return nil
    }

    /// - Returns: the name with the modifiers, or nil for a key that has none.
    public func key(_ key: RemoteKey, flags: UInt) -> String? {
        guard let name = name(of: key) else { return nil }
        return (KeyNames.modifiers.filter { flags & $0.bit != 0 }.map(\.name) + [name]).joined(separator: "+")
    }

    private func name(of key: RemoteKey) -> String? {
        for family in KeyNames.modifiers {
            if family.left == key.keyCode { return "left_\(family.name)" }
            if family.right == key.keyCode { return "right_\(family.name)" }
        }
        if let position = KeyNames.positions.first(where: { $0.keyCode == key.keyCode }) { return position.name }
        let character = KeyNames.character(of: key)
        return KeyNames.characters.first { $0.character == character }?.name
    }
}
