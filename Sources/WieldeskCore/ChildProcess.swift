import Foundation

/// Starts a program without a shell. It gets no open file of this process but
/// the three named here.
enum ChildProcess {
    /// - Parameters:
    ///   - arguments: with the name of the program first. No shell sees them.
    ///   - input: nil for none.
    ///   - searchPath: the PATH of the child, or nil for this process's own.
    ///   - isDisclaimed: see `disclaimResponsibility`.
    static func spawn(
        _ path: String, _ arguments: [String], input: Int32?, output: Int32, errors: Int32,
        searchPath: String? = nil, isDisclaimed: Bool = false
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
        // A group of its own, so that its children can be ended as well.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP))
        if isDisclaimed { disclaimResponsibility(&attributes) }

        var environment = ProcessInfo.processInfo.environment
        if let searchPath { environment["PATH"] = searchPath }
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
}
