import Foundation

/// A way to the remote computer that is not a connection of this Mac's own.
public protocol RemoteTunnel: AnyObject, Sendable {
    /// - Returns: a stream to the remote computer. The caller closes it, which
    ///   ends the tunnel too.
    func open() throws -> Int32
    /// The session is over.
    /// - Parameter completion: called on any thread, with the reason if the
    ///   tunnel was it.
    func end(hasFailed: Bool, completion: @escaping @Sendable (String?) -> Void)
}

/// `ssh -W`, which connects its standard input and output to the remote
/// computer. There is no local port that another user of this Mac could connect
/// to, or take first. When this app is gone, the stream is closed, and ssh ends.
public final class SSHTunnel: RemoteTunnel, @unchecked Sendable {
    public static let program = "/usr/bin/ssh"

    private let program: String
    private let arguments: [String]
    private let condition = NSCondition()
    private var pid: pid_t?
    private var status: Int32?
    private var complaint = Data()
    private var isComplaintComplete = false

    /// - Parameter configuration: a file to use instead of `~/.ssh/config`.
    public init(to host: String, port: Int, through server: SSHServer, program: String = SSHTunnel.program, configuration: String? = nil) {
        self.program = program
        arguments = Self.arguments(to: host, port: port, through: server, configuration: configuration)
    }

    static func arguments(to host: String, port: Int, through server: SSHServer, configuration: String? = nil) -> [String] {
        let options = [
            // There is no terminal to ask in. A new host key is an error then.
            "BatchMode=yes",
            "ConnectTimeout=15",
            "ServerAliveInterval=15",
            "ServerAliveCountMax=3",
            // The tunnel has to end with this process, and no other one.
            "ControlMaster=no",
            "ControlPath=none",
            "ForkAfterAuthentication=no",
            // -W turns these off only where the configuration says nothing.
            "ClearAllForwardings=yes",
            "ExitOnForwardFailure=yes",
            "PermitLocalCommand=no",
            "RemoteCommand=none",
            "Tunnel=no"
        ]
        let target = host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
        var arguments = ["ssh"] + (configuration.map { ["-F", $0] } ?? [])
        // Neither the agent nor the screen of this Mac is for that server.
        arguments += ["-a", "-x", "-T"] + options.flatMap { ["-o", $0] } + ["-W", target]
        if let user = server.address.user { arguments += ["-l", user] }
        if let port = server.address.port { arguments += ["-p", String(port)] }
        return arguments + ["--", server.address.host]
    }

    public func open() throws -> Int32 {
        var ends: [Int32] = [-1, -1]
        var messages: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        guard pipe(&messages) == 0 else {
            let code = errno
            ends.forEach { close($0) }
            throw POSIXError(.init(rawValue: code) ?? .EIO)
        }
        _ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(messages[0], F_SETFD, FD_CLOEXEC)
        defer {
            close(ends[1])
            close(messages[1])
        }
        do {
            // Not disclaimed: for the local network, ssh counts as this app.
            // The path is for a ProxyCommand in the user's configuration.
            let pid = try ChildProcess.spawn(
                program, arguments, input: ends[1], output: ends[1], errors: messages[1],
                searchPath: SettingCommand.searchPath
            )
            condition.withLock { self.pid = pid }
            watch(pid, messages: messages[0])
            return ends[0]
        } catch {
            close(ends[0])
            close(messages[0])
            throw error
        }
    }

    private func watch(_ pid: pid_t, messages: Int32) {
        Thread.detachNewThread { [self] in
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(messages, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                condition.withLock { complaint = (complaint + buffer[..<count]).suffix(4096) }
            }
            close(messages)
            condition.withLock {
                isComplaintComplete = true
                condition.broadcast()
            }
        }
        Thread.detachNewThread { [self] in
            // It stays a zombie until the lock is held, so that `signal` cannot
            // hit another process with the same number.
            var info = siginfo_t()
            while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) != 0, errno == EINTR {}
            condition.withLock {
                var status: Int32 = 0
                waitpid(pid, &status, 0)
                self.status = status
                self.pid = nil
                condition.broadcast()
            }
        }
    }

    private func signal(_ number: Int32) {
        condition.withLock { if let pid { kill(-pid, number) } }
    }

    /// - Returns: false if ssh, or something it started, still runs after that time.
    private func wait(seconds: TimeInterval) -> Bool {
        let deadline = Date(timeIntervalSinceNow: seconds)
        return condition.withLock {
            while pid != nil || !isComplaintComplete {
                guard condition.wait(until: deadline) else { return false }
            }
            return true
        }
    }

    public func end(hasFailed: Bool, completion: @escaping @Sendable (String?) -> Void) {
        // After a failure ssh is about to end by itself, and says why.
        if !hasFailed { signal(SIGTERM) }
        DispatchQueue.global().async { [self] in
            let hasEnded = wait(seconds: 2)
            completion(hasFailed ? message : nil)
            guard !hasEnded else { return }
            signal(SIGTERM)
            if !wait(seconds: 2) { signal(SIGKILL) }
        }
    }

    /// What ssh said, if it did not end well. Parts of it come from the server.
    private var message: String? {
        condition.withLock {
            guard let status, status != 0 else { return nil }
            let lines = String(decoding: complaint, as: UTF8.self).split(whereSeparator: \.isNewline).suffix(8).map { line in
                String(String.UnicodeScalarView(line.unicodeScalars.filter(ComputerAddress.isVisible)))
            }
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }
    }
}
