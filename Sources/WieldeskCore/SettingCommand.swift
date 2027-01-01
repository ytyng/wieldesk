import Foundation

public struct SettingCommandError: LocalizedError, Equatable {
    public let reason: String
    public var errorDescription: String? { reason }

    public init(reason: String) {
        self.reason = reason
    }
}

/// Runs a command from the configuration file, such as `op document get …`.
/// What it prints may be passwords: it is only ever returned, and never part of
/// an error.
public enum SettingCommand {
    /// Splits as a shell would, with quotes and backslashes. Nothing else of a
    /// shell works: no pipes, variables or `~`.
    /// - Returns: nil if a quote is not closed.
    public static func split(_ command: String) -> [String]? {
        var words: [String] = []
        var word: String?
        var quote: Character?
        var characters = command.makeIterator()
        while let character = characters.next() {
            switch (quote, character) {
            case ("'", "'"), ("\"", "\""):
                quote = nil
            case (nil, "'"), (nil, "\""):
                quote = character
                word = word ?? ""
            case (nil, "\\"), ("\"", "\\"):
                guard let next = characters.next() else { return nil }
                let isPlain = quote != nil && next != "\"" && next != "\\"
                word = (word ?? "") + (isPlain ? "\\" : "") + String(next)
            case (nil, _) where character.isWhitespace:
                if let word { words.append(word) }
                word = nil
            default:
                word = (word ?? "") + String(character)
            }
        }
        guard quote == nil else { return nil }
        return words + (word.map { [$0] } ?? [])
    }

    /// Blocks until the command has ended: not for the main thread.
    /// - Parameter input: what the command gets on its standard input.
    public static func run(_ command: String, input: Data? = nil, timeout: TimeInterval = 60) throws -> Data {
        guard let arguments = split(command), let program = arguments.first else {
            throw SettingCommandError(reason: "This is not a command, or a quote is not closed: \(command)")
        }
        guard let path = executable(program) else {
            throw SettingCommandError(reason: "\"\(program)\" was not found. Looked in \(searchPath).")
        }
        let deadline = Date(timeIntervalSinceNow: timeout)
        let output = Pipe()
        let errors = Pipe()
        let inputPipe = input.map { _ in Pipe() }
        let pid = try spawn(
            path, arguments,
            input: inputPipe?.fileHandleForReading.fileDescriptor,
            output: output.fileHandleForWriting.fileDescriptor,
            errors: errors.fileHandleForWriting.fileDescriptor
        )
        // Or reading would never come to an end.
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()
        try? inputPipe?.fileHandleForReading.close()

        // All at the same time: a command that prints while it still reads would
        // otherwise wait for this side, and this side for it.
        let group = DispatchGroup()
        let printed = Collected(), complaint = Collected()
        for (pipe, collected) in [(output, printed), (errors, complaint)] {
            DispatchQueue.global().async(group: group) {
                collected.data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            }
        }
        if let input, let handle = inputPipe?.fileHandleForWriting {
            // A command may end without reading everything; that is no reason to
            // be killed by SIGPIPE.
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
            DispatchQueue.global().async(group: group) {
                try? handle.write(contentsOf: input)
                try? handle.close()
            }
        }

        guard let status = wait(for: pid, until: deadline), group.wait(timeout: .now() + max(
            deadline.timeIntervalSinceNow, 1
        )) == .success else {
            kill(-pid, SIGKILL)
            throw SettingCommandError(
                reason: "No answer within \(Int(timeout)) seconds, perhaps because a prompt was left open: \(command)"
            )
        }
        guard status == 0 else {
            let text = String(decoding: complaint.data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            // A tool may complain about its input by quoting it.
            let quotesInput = input.map { quotes(text, $0) } ?? false
            let detail = quotesInput ? "Its message is not shown, because it quotes what it was given." : "\(text.suffix(600))"
            throw SettingCommandError(reason: "This command failed: \(command)\n\(detail)")
        }
        return printed.data
    }

    /// Whether `message` has a word of a value in `input` in it. The keys before
    /// a colon are no secret, and neither are words of one or two characters.
    private static func quotes(_ message: String, _ input: Data) -> Bool {
        String(decoding: input, as: UTF8.self).split(separator: "\n").contains { line in
            let value = line.firstIndex(of: ":").map { line[line.index(after: $0)...] } ?? line
            return value.split(whereSeparator: { " \t\"',".contains($0) }).contains { $0.count > 2 && message.contains($0) }
        }
    }

    /// An app started from the Finder has none of the folders Homebrew uses.
    private static var searchPath: String {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let missing = ["/opt/homebrew/bin", "/usr/local/bin"].filter { !path.split(separator: ":").contains($0[...]) }
        return ([path] + missing).joined(separator: ":")
    }

    private static func executable(_ program: String) -> String? {
        let candidates = program.contains("/")
            ? [program]
            : searchPath.split(separator: ":").map { "\($0)/\(program)" }
        return candidates.first { access($0, X_OK) == 0 }
    }

    /// - Returns: the exit status, or nil if the command still runs at `deadline`.
    private static func wait(for pid: pid_t, until deadline: Date) -> Int32? {
        var status: Int32 = 0
        while waitpid(pid, &status, WNOHANG) == 0 {
            guard deadline.timeIntervalSinceNow > 0 else {
                kill(-pid, SIGKILL)
                waitpid(pid, &status, 0)
                return nil
            }
            usleep(20_000)
        }
        return status
    }

    private static func spawn(
        _ path: String, _ arguments: [String], input: Int32?, output: Int32, errors: Int32
    ) throws -> pid_t {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if let input {
            posix_spawn_file_actions_adddup2(&actions, input, 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, output, 1)
        posix_spawn_file_actions_adddup2(&actions, errors, 2)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // A group of its own, so that a timeout ends its children as well.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP))
        disclaimResponsibility(&attributes)

        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPath
        var argv = arguments.map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, path, &actions, &attributes, &argv, &envp)
        guard code == 0 else {
            throw SettingCommandError(reason: "\(path) did not start: \(String(cString: strerror(code)))")
        }
        return pid
    }

    /// macOS holds the app that starts a command responsible for the files it
    /// opens, and refuses `op` the folder 1Password shares with it, without a
    /// prompt. This makes the command answer for itself, as in a terminal. The
    /// function is private, so it is looked up, and done without if it is gone.
    private static func disclaimResponsibility(_ attributes: inout posix_spawnattr_t?) {
        typealias SetDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
        let anyImage = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(anyImage, "responsibility_spawnattrs_setdisclaim") else { return }
        _ = unsafeBitCast(symbol, to: SetDisclaim.self)(&attributes, 1)
    }

    /// Written by one thread before the group is left, read after it is empty.
    private final class Collected: @unchecked Sendable {
        var data = Data()
    }
}
