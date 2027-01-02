import Foundation

/// What `wieldesk …` in a terminal means.
public enum CommandLineArguments: Equatable, Sendable {
    case help
    case version
    /// Without arguments: bring the app to the front.
    case show
    case open(OpenRequest)
    case keyMap(KeyMapRequest)
    case keyNames

    public struct Problem: Error, Equatable {
        public let reason: String
    }

    /// Words that are commands and not connections.
    private static let openWord = "open"
    private static let connectionWord = "connection"

    public static let usage = """
        Usage: wieldesk [open] TARGET [options]
               wieldesk
               wieldesk connection keys ACTION NAME [...]

        TARGET is the name of a saved connection, or an address:
          NAME                          wieldesk casper
          [USER@]HOST[:PORT]            wieldesk computer.local:5901
          vnc://[USER@]HOST[:PORT]      wieldesk vnc://me@192.168.1.10
        Without TARGET, the connection list comes to the front.

        Options:
          --ssh [USER@]SERVER[:PORT]    connect through an SSH server; HOST is then
                                        as seen from that server
          --full-screen                 show the remote screen on the whole display
          --maximized                   make the window as large as possible
          -h, --help                    show this help
          --version                     show the version

        Keys of this Mac that are others on the remote computer, for the saved
        connection NAME:
          wieldesk connection keys show NAME
          wieldesk connection keys set NAME FROM=TO...     left_command=left_control
          wieldesk connection keys remove NAME FROM...     left_command
          wieldesk connection keys preset NAME windows     replaces all entries
          wieldesk connection keys clear NAME
          wieldesk connection keys names                   lists the names of keys

        A connection named "open" or "connection" needs the word open before it:
          wieldesk open connection
        A name that begins with a dash comes after --:
          wieldesk -- -name
        """

    /// - Parameter arguments: without the name of the command.
    public init(_ arguments: [String]) throws {
        var targets: [String] = []
        var ssh: SSHServer?
        var window: WindowMode?
        var takesOptions = true
        /// Whether the first word may still be a command.
        var takesCommand = true
        var hasOpen = false

        func setServer(_ text: String) throws {
            guard ssh == nil else { throw Problem(reason: "--ssh is there twice.") }
            guard let server = SSHServer(text) else { throw Problem(reason: "--ssh: \(SSHServer.problem)") }
            ssh = server
        }
        func setWindow(_ mode: WindowMode) throws {
            guard window == nil || window == mode else {
                throw Problem(reason: "--full-screen and --maximized exclude each other.")
            }
            window = mode
        }

        var rest = arguments[...]
        while let argument = rest.popFirst() {
            guard takesOptions, argument.hasPrefix("-") else {
                if takesCommand {
                    takesCommand = false
                    if argument == Self.openWord {
                        hasOpen = true
                        continue
                    }
                    if argument == Self.connectionWord {
                        guard ssh == nil, window == nil else {
                            throw Problem(reason: "--ssh, --full-screen and --maximized are only for opening a connection.")
                        }
                        self = try Self.connection(Array(rest))
                        return
                    }
                }
                targets.append(argument)
                continue
            }
            switch argument {
            case "--":
                takesOptions = false
                takesCommand = false
            case "-h", "--help":
                self = .help
                return
            case "--version":
                self = .version
                return
            case "--full-screen": try setWindow(.fullScreen)
            case "--maximized": try setWindow(.maximized)
            case "--ssh":
                guard let text = rest.popFirst() else { throw Problem(reason: "--ssh needs a server.") }
                try setServer(text)
            case _ where argument.hasPrefix("--ssh="): try setServer(String(argument.dropFirst("--ssh=".count)))
            default: throw Problem(reason: "There is no option \(argument.prefix { $0 != "=" }).")
            }
        }

        guard targets.count <= 1 else {
            throw Problem(reason: "There is more than one target. A name with spaces needs quotes.")
        }
        guard let target = targets.first else {
            guard !hasOpen, ssh == nil, window == nil else { throw Problem(reason: "The target is missing.") }
            self = .show
            return
        }
        self = .open(OpenRequest(target: try Self.target(target), ssh: ssh, window: window))
    }

    private static func connection(_ words: [String]) throws -> CommandLineArguments {
        if words.prefix(while: { $0 != "--" }).contains(where: { ["-h", "--help"].contains($0) }) { return .help }
        guard words.first == "keys", words.count > 1 else {
            throw Problem(reason: "After \"connection\" comes \"keys\" and what to do with them. "
                + "To open a connection with this name: wieldesk open connection")
        }
        let action = words[1]
        var rest = Array(words.dropFirst(2))
        if action == "names", rest.isEmpty { return .keyNames }
        if rest.first == "--" {
            rest.removeFirst()
        } else if let option = rest.first(where: { $0.hasPrefix("-") }) {
            throw Problem(reason: "There is no option \(option.prefix { $0 != "=" }) here.")
        }
        guard let name = rest.first, !name.isEmpty else { throw Problem(reason: "The name of the connection is missing.") }
        let values = Array(rest.dropFirst())
        let request: KeyMapRequest
        switch (action, values.count) {
        case ("show", 0): request = KeyMapRequest(connection: name, action: .show)
        case ("clear", 0): request = KeyMapRequest(connection: name, action: .clear)
        case ("preset", 1): request = KeyMapRequest(connection: name, action: .preset(values[0]))
        case ("set", 1...): request = KeyMapRequest(connection: name, action: .set(values))
        case ("remove", 1...): request = KeyMapRequest(connection: name, action: .remove(values))
        case ("show", _), ("clear", _), ("preset", _), ("set", _), ("remove", _):
            throw Problem(reason: "\"\(action)\" got too few or too many words. A name with spaces needs quotes.")
        default: throw Problem(reason: "There is no action \"\(action)\" for keys.")
        }
        // Mistakes that do not depend on the connection are found without the app.
        do {
            if case .remove = request.action {
                try values.forEach { _ = try KeyMap.Chord($0, isRemote: false) }
            } else {
                _ = try request.applied(to: KeyMap())
            }
        } catch let problem as KeyMap.Problem {
            throw Problem(reason: problem.reason)
        }
        return .keyMap(request)
    }

    private static func target(_ text: String) throws -> OpenRequest.Target {
        guard !text.isEmpty else { throw Problem(reason: "The target is empty.") }
        guard let separator = text.range(of: "://") else { return .typed(text) }
        let scheme = text[..<separator.lowerBound].lowercased()
        guard let kind = RemoteProtocol(rawValue: scheme) else {
            throw Problem(reason: scheme == "wieldesk"
                ? "A wieldesk:// link is opened with: open LINK" : "Only vnc:// addresses are supported.")
        }
        var rest = text[separator.upperBound...]
        if rest.hasSuffix("/") { rest = rest.dropLast() }
        // Not shown, because it has the password in it.
        guard !OpenRequest.hasPassword(rest) else { throw Problem(reason: OpenRequest.passwordProblem) }
        guard var address = ComputerAddress(String(rest)), !address.host.contains(where: { "/?#%".contains($0) }) else {
            throw Problem(reason: "This is not an address like vnc://user@computer.local:5900.")
        }
        if let user = address.user {
            guard let decoded = user.removingPercentEncoding, decoded.unicodeScalars.allSatisfy(ComputerAddress.isVisible) else {
                throw Problem(reason: "The user name in the address is not valid.")
            }
            guard !decoded.contains(":") else { throw Problem(reason: OpenRequest.passwordProblem) }
            address.user = decoded
        }
        return .address(kind, address)
    }
}
