import Foundation
import Compression

enum DecompressError: Error, LocalizedError {
    case unsupported(String)
    case corrupt(String)
    var errorDescription: String? {
        switch self {
        case .unsupported(let s): return "不支持的压缩格式：\(s)"
        case .corrupt(let s): return "解压失败：\(s)"
        }
    }
}

/// gzip / xz decompression + gzip compression using Apple's Compression
/// framework (no third-party dependencies). bzip2 and zstd are not
/// available in the framework and are reported as unsupported.
enum ArchiveCompression {
    static func decompress(_ data: Data, filename: String) throws -> Data {
        let lower = filename.lowercased()
        if lower.hasSuffix(".gz") || data.starts(with: [0x1f, 0x8b]) {
            return try gunzip(data)
        }
        if lower.hasSuffix(".xz") || data.starts(with: [0xfd, 0x37, 0x7a, 0x58, 0x5a, 0x00]) {
            return try streamDecode(data, algorithm: COMPRESSION_LZMA)
        }
        if lower.hasSuffix(".bz2") { throw DecompressError.unsupported("bzip2") }
        if lower.hasSuffix(".zst") { throw DecompressError.unsupported("zstd") }
        if lower.hasSuffix(".lzma") {
            return try streamDecode(data, algorithm: COMPRESSION_LZMA)
        }
        return data // plain tar / plain index
    }

    // MARK: gzip

    static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else {
            throw DecompressError.corrupt("gzip 头无效")
        }
        let flg = bytes[3]
        var offset = 10
        if flg & 0x04 != 0 { // FEXTRA
            guard offset + 2 <= bytes.count else { throw DecompressError.corrupt("gzip") }
            let xlen = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
            offset += 2 + xlen
        }
        if flg & 0x08 != 0 { // FNAME
            while offset < bytes.count, bytes[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flg & 0x10 != 0 { // FCOMMENT
            while offset < bytes.count, bytes[offset] != 0 { offset += 1 }
            offset += 1
        }
        if flg & 0x02 != 0 { offset += 2 } // FHCRC
        guard offset < bytes.count - 8 else { throw DecompressError.corrupt("gzip") }
        let deflate = Data(bytes[offset..<(bytes.count - 8)])
        return try streamDecode(deflate, algorithm: COMPRESSION_ZLIB)
    }

    static func gzip(_ data: Data) throws -> Data {
        let deflate = try streamEncode(data, algorithm: COMPRESSION_ZLIB)
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3])
        out.append(deflate)
        var crc = crc32(data).littleEndian
        var size = UInt32(truncatingIfNeeded: data.count).littleEndian
        withUnsafeBytes(of: &crc) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &size) { out.append(contentsOf: $0) }
        return out
    }

    static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFFFFFF
        for b in data { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    // MARK: Compression framework streaming

    private static func streamDecode(_ data: Data, algorithm: compression_algorithm) throws -> Data {
        try stream(data, operation: COMPRESSION_STREAM_DECODE, algorithm: algorithm)
    }
    private static func streamEncode(_ data: Data, algorithm: compression_algorithm) throws -> Data {
        try stream(data, operation: COMPRESSION_STREAM_ENCODE, algorithm: algorithm)
    }

    private static func stream(_ data: Data, operation: compression_stream_operation,
                               algorithm: compression_algorithm) throws -> Data {
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!,
                                        dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
                                        src_size: 0,
                                        state: nil)
        let initStatus = compression_stream_init(&stream, operation, algorithm)
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw DecompressError.corrupt("compression init")
        }
        defer { compression_stream_destroy(&stream) }

        let chunk = 1 << 18
        var output = Data()
        var status = COMPRESSION_STATUS_OK
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let base = raw.bindMemory(to: UInt8.self).baseAddress
            stream.src_ptr = base ?? UnsafePointer<UInt8>(bitPattern: 1)!
            stream.src_size = data.count
            var buffer = [UInt8](repeating: 0, count: chunk)
            buffer.withUnsafeMutableBufferPointer { buf in
                repeat {
                    stream.dst_ptr = buf.baseAddress!
                    stream.dst_size = chunk
                    let flags = Int32(stream.src_size == 0 ? COMPRESSION_STREAM_FINALIZE.rawValue : 0)
                    status = compression_stream_process(&stream, flags)
                    let produced = chunk - stream.dst_size
                    if produced > 0 { output.append(contentsOf: UnsafeBufferPointer(start: buf.baseAddress, count: produced)) }
                } while status == COMPRESSION_STATUS_OK
            }
        }
        guard status == COMPRESSION_STATUS_END else {
            throw DecompressError.corrupt("compression stream")
        }
        return output
    }
}
