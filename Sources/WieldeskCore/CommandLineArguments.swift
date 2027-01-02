import Foundation

/// What `wieldesk …` in a terminal means.
public enum CommandLineArguments: Equatable, Sendable {
    case help
    case version
    /// Without arguments: bring the app to the front.
    case show
    case open(OpenRequest)

    public struct Problem: Error, Equatable {
        public let reason: String
    }

    /// Words that are commands and not connections. Only `open` does something
    /// yet; the other is kept free, so that no connection of that name opens
    /// today and is changed tomorrow.
    private static let openWord = "open"
    private static let reservedWord = "connection"

    public static let usage = """
        Usage: wieldesk [open] TARGET [options]
               wieldesk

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
                    if argument == Self.reservedWord {
                        throw Problem(
                            reason: "\"connection\" is kept for a command of a later version. "
                                + "To open a connection with this name: wieldesk open connection"
                        )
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
        if let at = rest.lastIndex(of: "@"), rest[..<at].contains(":") {
            throw Problem(reason: "A password does not belong on the command line, where other programs can read it. "
                + "Wieldesk asks for it.")
        }
        guard var address = ComputerAddress(String(rest)), !address.host.contains(where: { "/?#%".contains($0) }) else {
            throw Problem(reason: "This is not an address like vnc://user@computer.local:5900.")
        }
        if let user = address.user {
            guard let decoded = user.removingPercentEncoding, decoded.unicodeScalars.allSatisfy(ComputerAddress.isVisible) else {
                throw Problem(reason: "The user name in the address is not valid.")
            }
            address.user = decoded
        }
        return .address(kind, address)
    }
}
