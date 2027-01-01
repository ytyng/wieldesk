/// `wieldesk --connect <name or host[:port]> [--full-screen]`
public enum LaunchArguments {
    /// - Returns: what follows `--connect`, or nil.
    public static func connectTarget(_ arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: "--connect"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    public static func wantsFullScreen(_ arguments: [String]) -> Bool {
        arguments.contains("--full-screen")
    }

    /// The saved connection with that name or address, or a new one.
    /// - Returns: nil if the text is no address.
    public static func connection(for target: String, in saved: [Connection]) -> Connection? {
        if let match = saved.first(where: { $0.name == target })
            ?? saved.first(where: { $0.host == target || $0.address == target }) {
            return match
        }
        var host = target
        var port: Int?
        // More than one colon is an IPv6 address without a port.
        if target.hasPrefix("["), let end = target.firstIndex(of: "]") {
            host = String(target[target.index(after: target.startIndex)..<end])
            let rest = target[target.index(after: end)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":"), let number = Int(rest.dropFirst()) else { return nil }
                port = number
            }
        } else if target.filter({ $0 == ":" }).count == 1 {
            let parts = target.split(separator: ":", omittingEmptySubsequences: false)
            guard let number = Int(parts[1]) else { return nil }
            host = String(parts[0])
            port = number
        }
        let connection = Connection(name: target, host: host, port: port)
        return connection.problem == nil ? connection : nil
    }
}
