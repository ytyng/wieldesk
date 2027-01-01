// Wieldesk patch: this file is not part of upstream. It lets a client deal with
// messages that belong to one vendor's servers without teaching them to the
// library.

import Foundation

/// The rest of a server message, after its type byte.
public struct VNCMessageReader {
	let connection: NetworkConnectionReading

	/// - Returns: between 1 and `count` bytes, whatever has arrived.
	public func readSome(upTo count: Int) async throws -> Data {
		let data = try await connection.read(minimumLength: 1, maximumLength: count)

		// Without this an endless loop could ask a closed connection again.
		guard !data.isEmpty else { throw VNCError.protocol(.invalidData) }

		return data
	}

	/// For small counts: the memory is reserved before the bytes arrive.
	public func read(_ count: Int) async throws -> Data {
		try await connection.read(length: count)
	}
}

/// Has to read the whole message, or the next one begins in the middle of it.
/// - Returns: false if the message type is unknown here too. That ends the
///   connection, as it does without a handler.
public typealias VNCForeignMessageHandler = (_ messageType: UInt8, _ reader: VNCMessageReader) async throws -> Bool

struct VNCForeignMessage: VNCSendableMessage {
	let data: Data

	var messageType: UInt8 { data.first ?? 0 }

	func send(connection: NetworkConnectionWriting) async throws {
		try await connection.write(data: data)
	}
}

public extension VNCConnection {
	/// Sends whole messages as they are, in turn with the input. Nothing leaves
	/// before the handshake is over.
	func sendForeignMessage(_ data: Data) {
		enqueueClientToServerMessage(VNCForeignMessage(data: data))
	}
}
