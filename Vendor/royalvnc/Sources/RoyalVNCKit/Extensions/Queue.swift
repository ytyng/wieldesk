#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

// Wieldesk patch: a class with a lock. Input is enqueued on the caller's thread
// while the send task dequeues on another one.
final class Queue<T>: @unchecked Sendable {
	private var list = [T]()
	private let lock = NSLock()

	func enqueue(_ element: T) {
		lock.withLock { list.append(element) }
	}

	func dequeue() -> T? {
		lock.withLock { list.isEmpty ? nil : list.removeFirst() }
	}

	func clear() {
		lock.withLock { list.removeAll() }
	}

	var isEmpty: Bool {
		lock.withLock { list.isEmpty }
	}
}
