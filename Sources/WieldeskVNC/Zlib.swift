import Foundation
import zlib

enum Zlib {
    struct Failure: Error {}

    /// A whole stream that ends in a sync flush and has no final block.
    static func syncFlushed(_ data: Data) -> Data? {
        // zlib keeps the address of the stream.
        let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        stream.initialize(to: z_stream())
        defer { stream.deallocate() }
        guard deflateInit_(stream, Z_DEFAULT_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { return nil }
        defer { deflateEnd(stream) }
        // A flush adds an empty block to what deflateBound counts.
        var output = Data(count: Int(deflateBound(stream, uLong(data.count))) + 16)
        var input = data
        let isDone = input.withUnsafeMutableBytes { input in
            output.withUnsafeMutableBytes { output in
                stream.pointee.next_in = input.bindMemory(to: Bytef.self).baseAddress
                stream.pointee.avail_in = uInt(input.count)
                stream.pointee.next_out = output.bindMemory(to: Bytef.self).baseAddress
                stream.pointee.avail_out = uInt(output.count)
                return deflate(stream, Z_SYNC_FLUSH) == Z_OK && stream.pointee.avail_in == 0
                    && stream.pointee.avail_out > 0
            }
        }
        guard isDone else { return nil }
        return output.prefix(Int(stream.pointee.total_out))
    }

    /// Inflates in pieces, so that what is in the way is never in memory whole.
    final class Inflater {
        private let stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        private var buffer = [UInt8](repeating: 0, count: 1 << 16)
        private var room: Int
        private var hasEnded = false

        /// - Parameter limit: more output than this is a failure.
        init(limit: Int) throws {
            room = limit
            stream.initialize(to: z_stream())
            guard inflateInit_(stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                stream.deallocate()
                throw Failure()
            }
        }

        deinit {
            inflateEnd(stream)
            stream.deallocate()
        }

        func inflate(_ data: Data, _ output: (ArraySlice<UInt8>) throws -> Void) throws {
            var input = data
            try input.withUnsafeMutableBytes { input in
                stream.pointee.next_in = input.bindMemory(to: Bytef.self).baseAddress
                stream.pointee.avail_in = uInt(input.count)
                // A full buffer may leave output behind in the stream.
                var isFull = false
                while !hasEnded, stream.pointee.avail_in > 0 || isFull {
                    let status = buffer.withUnsafeMutableBufferPointer { buffer in
                        stream.pointee.next_out = buffer.baseAddress
                        stream.pointee.avail_out = uInt(buffer.count)
                        return zlib.inflate(stream, Z_NO_FLUSH)
                    }
                    let count = buffer.count - Int(stream.pointee.avail_out)
                    isFull = stream.pointee.avail_out == 0
                    // Z_BUF_ERROR: nothing was left behind after all.
                    guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR, count <= room else {
                        throw Failure()
                    }
                    room -= count
                    hasEnded = status == Z_STREAM_END
                    if count > 0 { try output(buffer[..<count]) }
                    if status == Z_BUF_ERROR { break }
                }
            }
        }
    }
}
