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
	private var isHandlingElement = false

	func enqueue(_ element: T) {
		lock.withLock { list.append(element) }
	}

	func dequeue() -> T? {
		lock.withLock {
			guard !list.isEmpty else { return nil }
			isHandlingElement = true
			return list.removeFirst()
		}
	}

	/// The element from the last `dequeue()` has been dealt with.
	func finishElement() {
		lock.withLock { isHandlingElement = false }
	}

	var isIdle: Bool {
		lock.withLock { list.isEmpty && !isHandlingElement }
	}

	func clear() {
		lock.withLock { list.removeAll() }
	}
}
