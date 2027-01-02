import Foundation

/// How the command line tool reaches the running app: a socket in a folder that
/// only this user can open. Web pages cannot get here, unlike to a link, so what
/// arrives is not asked about again.
public enum CommandSocket {
    public struct Refusal: Error, Equatable {
        public let reason: String
    }

    public static let standardFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/com.ytyng.wieldesk")

    private static let sizeLimit = 64 * 1024

    // MARK: In the app

    /// Listens until the process ends.
    /// - Parameter handler: called on a thread of its own for each request.
    /// - Returns: false if another running copy of the app listens already.
    public static func listen(in folder: URL = standardFolder, handler: @escaping @Sendable (AppCommand) -> AppAnswer) throws -> Bool {
        try makePrivate(folder)
        // Never closed: it is free again when the process ends, however it does, and a socket
        // file that was left behind may then be replaced.
        let lock = open(folder.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw error() }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            close(lock)
            return false
        }
        let path = path(in: folder)
        unlink(path)
        let listener = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = fcntl(listener, F_SETFD, FD_CLOEXEC)
        guard try withAddress(path, { bind(listener, $0, $1) }) == 0, chmod(path, 0o600) == 0,
              Darwin.listen(listener, 8) == 0 else {
            let error = error()
            close(listener)
            throw error
        }
        Thread.detachNewThread {
            while true {
                let client = accept(listener, nil, nil)
                if client < 0 {
                    if errno == EINTR || errno == ECONNABORTED { continue }
                    break
                }
                // A change that waits for 1Password must not hold up the others.
                Thread.detachNewThread {
                    serve(client, handler)
                    close(client)
                }
            }
            close(listener)
        }
        return true
    }

    private static func serve(_ client: Int32, _ handler: (AppCommand) -> AppAnswer) {
        prepare(client, timeout: 2)
        guard isSameUser(client), let data = receive(client) else { return }
        let answer = (try? JSONDecoder().decode(AppCommand.self, from: data)).map(handler)
            ?? AppAnswer(problem: "The running Wieldesk is another version. Quit it and try again.")
        if let data = try? JSONEncoder().encode(answer) { _ = send(client, data) }
    }

    private static func makePrivate(_ folder: URL) throws {
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        var status = stat()
        guard lstat(folder.path, &status) == 0 else { throw error() }
        guard status.st_mode & S_IFMT == S_IFDIR, status.st_uid == geteuid() else { throw POSIXError(.EPERM) }
        if status.st_mode & 0o077 != 0, chmod(folder.path, 0o700) != 0 { throw error() }
    }

    // MARK: In the command

    /// - Returns: nil if no app listens.
    /// - Throws: a `Refusal` with the app's reason.
    public static func send(_ command: AppCommand, in folder: URL = standardFolder) throws -> AppAnswer? {
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(server) }
        // Longer than the app takes to give up waiting for itself. A change of a
        // connection runs up to three commands, each for a minute at most.
        prepare(server, timeout: command.isSlow ? 240 : 10)
        guard try withAddress(path(in: folder), { connect(server, $0, $1) }) == 0 else {
            guard [ENOENT, ECONNREFUSED].contains(errno) else { throw error() }
            return nil
        }
        guard isSameUser(server) else { throw POSIXError(.EPERM) }
        guard send(server, try JSONEncoder().encode(command)) else { throw error() }
        shutdown(server, SHUT_WR)
        guard let data = receive(server), let answer = try? JSONDecoder().decode(AppAnswer.self, from: data) else {
            throw Refusal(reason: "Wieldesk did not answer.")
        }
        if let problem = answer.problem { throw Refusal(reason: problem) }
        return answer
    }

    // MARK: Both

    private static func path(in folder: URL) -> String {
        folder.appendingPathComponent("command.sock").path
    }

    private static func error() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private static func prepare(_ socket: Int32, timeout: Int) {
        var time = timeval(tv_sec: timeout, tv_usec: 0)
        var on: Int32 = 1
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
    }

    private static func isSameUser(_ socket: Int32) -> Bool {
        var user = uid_t.max, group = gid_t.max
        return getpeereid(socket, &user, &group) == 0 && user == geteuid()
    }

    /// - Returns: everything up to the end, or nil if it is too much or too slow.
    private static func receive(_ socket: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(socket, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { return nil }
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[..<count])
            guard data.count <= sizeLimit else { return nil }
        }
    }

    private static func send(_ socket: Int32, _ data: Data) -> Bool {
        var rest = [UInt8](data)[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { write(socket, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            rest = rest.dropFirst(count)
        }
        return true
    }

    private static func withAddress<Result>(
        _ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result
    ) throws -> Result {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
