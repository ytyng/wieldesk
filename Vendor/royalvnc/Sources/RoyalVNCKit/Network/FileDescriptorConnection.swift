// Wieldesk patch: a new file.

import Dispatch
import Foundation

/// A connection somebody else has made, such as through an SSH tunnel: a stream
/// socket, which this class owns.
final class FileDescriptorConnection: NetworkConnection, @unchecked Sendable {
    /// For the first byte. The way to the server may be open without an end.
    private static let timeout: Int32 = 45_000

    private let descriptor: Int32
    private let reading = DispatchQueue(label: "wieldesk.stream.reading", qos: .userInteractive)
    private let writing = DispatchQueue(label: "wieldesk.stream.writing", qos: .userInteractive)
    private let lock = NSLock()
    private var isCancelled = false
    private var handler: NetworkConnectionStatusUpdateHandler?
    private var currentStatus = NetworkConnectionStatus.setup

    /// Only used on `reading`.
    private var buffer = [UInt8]()
    private var position = 0
    private var hasReceived = false

    init(settings: NetworkConnectionSettings) {
        descriptor = settings.fileDescriptor ?? -1
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    deinit {
        if !isCancelled { close(descriptor) }
    }

    var status: NetworkConnectionStatus { lock.withLock { currentStatus } }

    var isReady: Bool {
        if case .ready = status { return true }
        return false
    }

    func setStatusUpdateHandler(_ statusUpdateHandler: NetworkConnectionStatusUpdateHandler?) {
        lock.withLock { handler = statusUpdateHandler }
    }

    func start(queue: DispatchQueue) {
        queue.async { [self] in
            let handler = lock.withLock {
                if !isCancelled { currentStatus = .ready }
                return isCancelled ? nil : self.handler
            }
            handler?(.ready)
        }
    }

    func cancel() {
        let isFirst = lock.withLock {
            defer {
                isCancelled = true
                currentStatus = .cancelled
            }
            return !isCancelled
        }
        guard isFirst else { return }
        // Wakes up whoever waits for the socket. Its number may be used again
        // only once nobody does.
        shutdown(descriptor, SHUT_RDWR)
        reading.async { [self] in
            writing.async { [self] in close(descriptor) }
        }
    }

    private func throwIfCancelled() throws {
        if lock.withLock({ isCancelled }) { throw VNCError.connection(.cancelled) }
    }

    func read(minimumLength: Int, maximumLength: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            reading.async { [self] in
                continuation.resume(with: Result { try take(minimumLength, maximumLength) })
            }
        }
    }

    private func take(_ minimum: Int, _ maximum: Int) throws -> Data {
        while buffer.count - position < minimum { try fill() }
        let end = min(position + maximum, buffer.count)
        defer { position = end }
        return Data(buffer[position..<end])
    }

    private func fill() throws {
        try throwIfCancelled()
        if !hasReceived {
            var descriptors = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            if poll(&descriptors, 1, Self.timeout) == 0 { throw POSIXError(.ETIMEDOUT) }
        }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        let count = Foundation.read(descriptor, &chunk, chunk.count)
        if count < 0 {
            if errno == EINTR { return }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard count > 0 else { throw VNCError.connection(.closed) }
        hasReceived = true
        buffer.removeFirst(position)
        position = 0
        buffer += chunk[..<count]
    }

    func write(data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writing.async { [self] in
                continuation.resume(with: Result { try put([UInt8](data)) })
            }
        }
    }

    private func put(_ data: [UInt8]) throws {
        try throwIfCancelled()
        var rest = data[...]
        while !rest.isEmpty {
            let count = rest.withUnsafeBytes { Foundation.write(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            rest = rest.dropFirst(count)
        }
    }
}
