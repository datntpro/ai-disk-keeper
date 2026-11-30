import Compression
import CryptoKit
import Darwin
import Foundation

public enum GzipError: Error, Equatable, Sendable {
    case io(String, Int32)
    case invalidHeader
    case invalidTrailer
    case crcMismatch(expected: UInt32, actual: UInt32)
    case sizeMismatch(expected: UInt32, actual: UInt32)
    case compressionFailed
    case decompressionFailed
}

/// IEEE 802.3 CRC-32 (RFC 1952).
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func update(_ crc: UInt32, bytes: UnsafeRawBufferPointer) -> UInt32 {
        var c = ~crc
        for b in bytes {
            let idx = Int((c ^ UInt32(b)) & 0xFF)
            c = table[idx] ^ (c >> 8)
        }
        return ~c
    }

    static func update(_ crc: UInt32, data: Data) -> UInt32 {
        data.withUnsafeBytes { update(crc, bytes: $0) }
    }
}

/// Streaming RFC 1952 gzip via Apple's `Compression` framework (`COMPRESSION_ZLIB` raw deflate). No subprocess.
public enum Gzip {
    public struct CompressResult: Sendable, Equatable {
        public let originalBytes: Int64
        public let compressedBytes: Int64
        public let originalSHA256: String
        public let compressedSHA256: String

        public init(originalBytes: Int64, compressedBytes: Int64, originalSHA256: String, compressedSHA256: String) {
            self.originalBytes = originalBytes
            self.compressedBytes = compressedBytes
            self.originalSHA256 = originalSHA256
            self.compressedSHA256 = compressedSHA256
        }
    }

    public struct DecompressResult: Sendable, Equatable {
        public let decompressedBytes: Int64
        public let decompressedSHA256: String

        public init(decompressedBytes: Int64, decompressedSHA256: String) {
            self.decompressedBytes = decompressedBytes
            self.decompressedSHA256 = decompressedSHA256
        }
    }

    private static let chunkSize = 65_536
    private static let header: [UInt8] = [0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03]

    /// In-memory helper for small buffers (e.g. 1 MiB ratio sampling).
    public static func compress(_ data: Data) throws -> Data {
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw GzipError.compressionFailed
        }
        defer { compression_stream_destroy(&stream) }

        var out = Data(header)
        let crc = CRC32.update(0, data: data)
        var dst = [UInt8](repeating: 0, count: chunkSize)

        try data.withUnsafeBytes { raw in
            let base = raw.bindMemory(to: UInt8.self)
            stream.src_ptr = base.baseAddress ?? UnsafePointer<UInt8>(bitPattern: 1)!
            stream.src_size = raw.count

            var status = COMPRESSION_STATUS_OK
            while status != COMPRESSION_STATUS_END {
                let flags = Int32(COMPRESSION_STREAM_FINALIZE.rawValue)
                let written: Int = dst.withUnsafeMutableBufferPointer { buf in
                    stream.dst_ptr = buf.baseAddress!
                    stream.dst_size = buf.count
                    status = compression_stream_process(&stream, flags)
                    return buf.count - stream.dst_size
                }
                if status == COMPRESSION_STATUS_ERROR { throw GzipError.compressionFailed }
                if written > 0 { out.append(contentsOf: dst.prefix(written)) }
            }
        }

        appendUInt32LE(crc, to: &out)
        appendUInt32LE(UInt32(truncatingIfNeeded: data.count), to: &out)
        return out
    }

    /// Streams `srcFD` → `dstFD` in fixed-size chunks while computing SHA-256 of both streams.
    public static func compressStream(from srcFD: Int32, to dstFD: Int32) throws -> CompressResult {
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw GzipError.compressionFailed
        }
        defer { compression_stream_destroy(&stream) }

        var origHasher = SHA256()
        var compHasher = SHA256()
        var compBytes: Int64 = 0
        var origBytes: Int64 = 0
        var crc: UInt32 = 0

        func writeOut(_ ptr: UnsafePointer<UInt8>, count: Int) throws {
            guard count > 0 else { return }
            try writeAll(fd: dstFD, ptr: ptr, count: count)
            compHasher.update(bufferPointer: UnsafeRawBufferPointer(start: ptr, count: count))
            compBytes += Int64(count)
        }

        try header.withUnsafeBufferPointer { buf in
            try writeOut(buf.baseAddress!, count: buf.count)
        }

        var inBuf = [UInt8](repeating: 0, count: chunkSize)
        var outBuf = [UInt8](repeating: 0, count: chunkSize)
        var eof = false
        var status = COMPRESSION_STATUS_OK

        while status != COMPRESSION_STATUS_END {
            let nRead: Int
            if !eof {
                nRead = try inBuf.withUnsafeMutableBufferPointer { buf in
                    try readChunk(fd: srcFD, ptr: buf.baseAddress!, capacity: buf.count)
                }
                if nRead == 0 {
                    eof = true
                } else {
                    inBuf.withUnsafeBytes { raw in
                        let slice = UnsafeRawBufferPointer(rebasing: raw.prefix(nRead))
                        origHasher.update(bufferPointer: slice)
                        crc = CRC32.update(crc, bytes: slice)
                    }
                    origBytes += Int64(nRead)
                }
            } else {
                nRead = 0
            }

            let flags = eof ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            try inBuf.withUnsafeBufferPointer { inPtr in
                stream.src_ptr = inPtr.baseAddress!
                stream.src_size = nRead
                while true {
                    let written: Int = outBuf.withUnsafeMutableBufferPointer { outPtr in
                        stream.dst_ptr = outPtr.baseAddress!
                        stream.dst_size = outPtr.count
                        status = compression_stream_process(&stream, flags)
                        return outPtr.count - stream.dst_size
                    }
                    if status == COMPRESSION_STATUS_ERROR { throw GzipError.compressionFailed }
                    if written > 0 {
                        try outBuf.withUnsafeBufferPointer { try writeOut($0.baseAddress!, count: written) }
                    }
                    if status == COMPRESSION_STATUS_END { break }
                    if stream.src_size == 0 && stream.dst_size > 0 { break }
                }
            }
        }

        var trailer = Data()
        appendUInt32LE(crc, to: &trailer)
        appendUInt32LE(UInt32(truncatingIfNeeded: origBytes), to: &trailer)
        try trailer.withUnsafeBytes { raw in
            try writeOut(raw.bindMemory(to: UInt8.self).baseAddress!, count: raw.count)
        }

        return CompressResult(
            originalBytes: origBytes,
            compressedBytes: compBytes,
            originalSHA256: hex(origHasher.finalize()),
            compressedSHA256: hex(compHasher.finalize())
        )
    }

    /// Streams and verifies an RFC 1952 gzip file from `srcFD`. Writes decompressed bytes to `dstFD` when non-nil.
    public static func decompressStream(from srcFD: Int32, to dstFD: Int32?) throws -> DecompressResult {
        var reader = FDReader(fd: srcFD, chunkSize: chunkSize)
        try parseHeader(&reader)

        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw GzipError.decompressionFailed
        }
        defer { compression_stream_destroy(&stream) }

        var outBuf = [UInt8](repeating: 0, count: chunkSize)
        var hasher = SHA256()
        var crc: UInt32 = 0
        var totalBytes: Int64 = 0
        var status = COMPRESSION_STATUS_OK

        // Hold back the final 8 bytes so `COMPRESSION_ZLIB`'s bit-buffer lookahead can never swallow the gzip trailer.
        var tail = reader.takeAvailableBytes()
        var eof = false
        func refillPayload() throws -> [UInt8] {
            while !eof && tail.count <= 8 {
                let chunk = try reader.readSome(chunkSize)
                if chunk.isEmpty { eof = true } else { tail.append(contentsOf: chunk) }
            }
            guard tail.count > 8 else { return [] }
            let emitCount = tail.count - 8
            let payload = Array(tail.prefix(emitCount))
            tail.removeFirst(emitCount)
            return payload
        }

        var unconsumedPayload = 0
        while status != COMPRESSION_STATUS_END {
            let chunk = try refillPayload()
            if chunk.isEmpty {
                // EOF reached: nothing left before the 8-byte trailer, finalize deflate.
                let written: Int = outBuf.withUnsafeMutableBufferPointer { outPtr in
                    stream.src_ptr = UnsafePointer<UInt8>(bitPattern: 1)!
                    stream.src_size = 0
                    stream.dst_ptr = outPtr.baseAddress!
                    stream.dst_size = outPtr.count
                    status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    return outPtr.count - stream.dst_size
                }
                if status == COMPRESSION_STATUS_ERROR { throw GzipError.decompressionFailed }
                if written > 0 {
                    try handleDecompressed(outBuf, count: written, to: dstFD, hasher: &hasher, crc: &crc, total: &totalBytes)
                }
                if status != COMPRESSION_STATUS_END { throw GzipError.invalidTrailer }
                break
            }

            try chunk.withUnsafeBufferPointer { inPtr in
                stream.src_ptr = inPtr.baseAddress!
                stream.src_size = chunk.count
                while true {
                    let written: Int = outBuf.withUnsafeMutableBufferPointer { outPtr in
                        stream.dst_ptr = outPtr.baseAddress!
                        stream.dst_size = outPtr.count
                        status = compression_stream_process(&stream, 0)
                        return outPtr.count - stream.dst_size
                    }
                    if status == COMPRESSION_STATUS_ERROR { throw GzipError.decompressionFailed }
                    if written > 0 {
                        try handleDecompressed(outBuf, count: written, to: dstFD, hasher: &hasher, crc: &crc, total: &totalBytes)
                    }
                    if status == COMPRESSION_STATUS_END {
                        unconsumedPayload = stream.src_size
                        break
                    }
                    if stream.src_size == 0 && stream.dst_size > 0 { break }
                }
            }
        }

        if unconsumedPayload > 0 { throw GzipError.invalidTrailer }
        while !eof {
            let more = try reader.readSome(chunkSize)
            if more.isEmpty { eof = true } else { throw GzipError.invalidTrailer }
        }
        guard tail.count == 8 else { throw GzipError.invalidTrailer }
        let trailer = tail

        let expectedCRC = readUInt32LE(trailer, offset: 0)
        let expectedSize = readUInt32LE(trailer, offset: 4)
        guard crc == expectedCRC else { throw GzipError.crcMismatch(expected: expectedCRC, actual: crc) }
        let actualSize = UInt32(truncatingIfNeeded: totalBytes)
        guard actualSize == expectedSize else { throw GzipError.sizeMismatch(expected: expectedSize, actual: actualSize) }

        return DecompressResult(decompressedBytes: totalBytes, decompressedSHA256: hex(hasher.finalize()))
    }

    // MARK: Helpers

    private static func handleDecompressed(
        _ buf: [UInt8], count: Int, to dstFD: Int32?, hasher: inout SHA256, crc: inout UInt32, total: inout Int64
    ) throws {
        if let dstFD {
            try buf.withUnsafeBufferPointer { try writeAll(fd: dstFD, ptr: $0.baseAddress!, count: count) }
        }
        buf.withUnsafeBytes { raw in
            let slice = UnsafeRawBufferPointer(rebasing: raw.prefix(count))
            hasher.update(bufferPointer: slice)
            crc = CRC32.update(crc, bytes: slice)
        }
        total += Int64(count)
    }

    private static func parseHeader(_ reader: inout FDReader) throws {
        let h = try reader.readExact(10)
        guard h.count == 10, h[0] == 0x1F, h[1] == 0x8B, h[2] == 0x08 else { throw GzipError.invalidHeader }
        let flg = h[3]
        guard (flg & 0xE0) == 0 else { throw GzipError.invalidHeader }
        if (flg & 0x04) != 0 { // FEXTRA
            let lenBytes = try reader.readExact(2)
            guard lenBytes.count == 2 else { throw GzipError.invalidHeader }
            let extraLen = Int(lenBytes[0]) | (Int(lenBytes[1]) << 8)
            let extra = try reader.readExact(extraLen)
            guard extra.count == extraLen else { throw GzipError.invalidHeader }
        }
        if (flg & 0x08) != 0 { try reader.skipCString() } // FNAME
        if (flg & 0x10) != 0 { try reader.skipCString() } // FCOMMENT
        if (flg & 0x02) != 0 { // FHCRC
            let hcrc = try reader.readExact(2)
            guard hcrc.count == 2 else { throw GzipError.invalidHeader }
        }
    }

    private struct FDReader {
        let fd: Int32
        private var buffer: [UInt8]
        private var start = 0
        private var end = 0

        init(fd: Int32, chunkSize: Int) {
            self.fd = fd
            self.buffer = [UInt8](repeating: 0, count: chunkSize)
        }

        var available: Int { end - start }

        mutating func fill() throws -> Int {
            if start == end { start = 0; end = 0 }
            else if start > 0 {
                buffer.withUnsafeMutableBufferPointer { buf in
                    buf.baseAddress!.update(from: buf.baseAddress! + start, count: end - start)
                }
                end -= start
                start = 0
            }
            let n = try buffer.withUnsafeMutableBufferPointer { buf in
                try readChunk(fd: fd, ptr: buf.baseAddress! + end, capacity: buf.count - end)
            }
            end += n
            return n
        }

        mutating func readExact(_ count: Int) throws -> [UInt8] {
            var out: [UInt8] = []
            out.reserveCapacity(count)
            while out.count < count {
                if available == 0 {
                    let n = try fill()
                    if n == 0 { break }
                }
                let take = min(count - out.count, available)
                out.append(contentsOf: buffer[start..<(start + take)])
                start += take
            }
            return out
        }

        mutating func skipCString() throws {
            while true {
                if available == 0 {
                    let n = try fill()
                    if n == 0 { throw GzipError.invalidHeader }
                }
                let byte = buffer[start]
                start += 1
                if byte == 0 { return }
            }
        }

        func withBuffer<T>(_ body: (UnsafePointer<UInt8>, Int) throws -> T) throws -> T {
            let count = available
            return try buffer.withUnsafeBufferPointer { buf in
                try body(buf.baseAddress! + start, count)
            }
        }

        mutating func takeAvailableBytes() -> [UInt8] {
            guard available > 0 else { return [] }
            let out = Array(buffer[start..<end])
            start = 0
            end = 0
            return out
        }

        mutating func readSome(_ maxBytes: Int) throws -> [UInt8] {
            if available > 0 { return takeAvailableBytes() }
            let n = try fill()
            guard n > 0 else { return [] }
            return takeAvailableBytes()
        }

        mutating func consume(_ n: Int) {
            start += n
        }
    }

    private static func readChunk(fd: Int32, ptr: UnsafeMutablePointer<UInt8>, capacity: Int) throws -> Int {
        while true {
            let n = Darwin.read(fd, ptr, capacity)
            if n < 0 {
                if errno == EINTR { continue }
                throw GzipError.io("read", errno)
            }
            return n
        }
    }

    private static func writeAll(fd: Int32, ptr: UnsafePointer<UInt8>, count: Int) throws {
        var offset = 0
        while offset < count {
            let n = Darwin.write(fd, ptr + offset, count - offset)
            if n < 0 {
                if errno == EINTR { continue }
                throw GzipError.io("write", errno)
            }
            offset += n
        }
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func readUInt32LE(_ bytes: [UInt8], offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
