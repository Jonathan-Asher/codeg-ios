import Compression
import Foundation

/// The compressed frames of the event socket. A client that offers
/// ``protocolName`` gets every frame over a few kilobytes as a binary
/// message: the zlib stream (RFC 1950) of the same JSON text. An attach
/// snapshot shrinks to about a fifth, which on a slow line is the difference
/// between two seconds and ten. A server that doesn't know the name sends
/// text, as before.
enum CompressedFrame {
    static let protocolName = "codeg-deflate"

    /// The text of a compressed message, or nil when it isn't one, is cut
    /// short, or unpacks to more than `limit` bytes.
    static func inflate(_ data: Data, limit: Int) -> Data? {
        // Two header bytes, deflate data, then the text's checksum. The
        // Compression framework's "zlib" is the deflate data alone.
        guard data.count > 6 else { return nil }
        let header = (Int(data[data.startIndex]), Int(data[data.startIndex + 1]))
        let isZlib = header.0 & 0x0F == 8 && (header.0 << 8 | header.1) % 31 == 0
        // No preset dictionary: there would be no way to know which.
        guard isZlib, header.1 & 0x20 == 0 else { return nil }
        let body = data.dropFirst(2)

        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { return nil }
        defer { compression_stream_destroy(stream) }

        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }

        return body.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Data? in
            guard let source = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            stream.pointee.src_ptr = source
            stream.pointee.src_size = raw.count
            var text = Data()
            while true {
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = chunk
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunk - stream.pointee.dst_size
                text.append(buffer, count: produced)
                guard text.count <= limit else { return nil }
                switch status {
                case COMPRESSION_STATUS_END:
                    return text
                case COMPRESSION_STATUS_OK where produced > 0:
                    continue
                default:
                    // An error, or data that stops before its end.
                    return nil
                }
            }
        }
    }
}
