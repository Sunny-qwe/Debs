import Foundation

struct ArMember {
    var name: String
    var data: Data
    var mode: Int
}

struct TarEntry {
    var path: String
    var data: Data
    var mode: Int
    var isDirectory: Bool
    var linkName: String? // symlink target
    var typeFlag: UInt8
}

enum DebError: Error, LocalizedError {
    case notDeb, missingMember(String), badTar(String), io(String)
    var errorDescription: String? {
        switch self {
        case .notDeb: return "不是有效的 .deb 文件"
        case .missingMember(let s): return "deb 缺少 \(s)"
        case .badTar(let s): return "tar 解析失败：\(s)"
        case .io(let s): return s
        }
    }
}

/// Minimal ar + tar (ustar/pax/gnu-longname) reader and writer,
/// enough to unpack, edit and repack .deb files.
enum DebArchive {
    // MARK: ar

    static func parseAr(_ data: Data) throws -> [ArMember] {
        let bytes = [UInt8](data)
        guard bytes.count > 8, String(decoding: bytes[0..<8], as: UTF8.self) == "!<arch>\n" else {
            throw DebError.notDeb
        }
        var members: [ArMember] = []
        var offset = 8
        var longNames = Data()
        while offset + 60 <= bytes.count {
            let header = Array(bytes[offset..<(offset + 60)])
            guard header[58] == 0x60, header[59] == 0x0A else { break }
            func field(_ r: Range<Int>) -> String {
                String(decoding: header[r], as: UTF8.self)
                    .trimmingCharacters(in: .whitespaces)
            }
            var name = field(0..<16)
            let size = Int(field(48..<58)) ?? 0
            let mode = Int(field(40..<48), radix: 8) ?? 0o100644
            let start = offset + 60
            guard start + size <= bytes.count else { throw DebError.notDeb }
            var payload = Data(bytes[start..<(start + size)])
            if name == "//" {
                longNames = payload
            } else if name.hasPrefix("/") && name.count > 1,
                      let idx = Int(name.dropFirst()), idx < longNames.count {
                let tail = longNames.subdata(in: idx..<longNames.count)
                let end = tail.firstIndex(of: 0x0A) ?? tail.endIndex
                name = String(decoding: tail[..<end], as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            } else if name.hasPrefix("#1/"), let n = Int(name.dropFirst(3)), n <= payload.count {
                name = String(decoding: payload[..<n], as: UTF8.self)
                payload = payload.subdata(in: n..<payload.count)
            } else {
                name = name.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            }
            if name != "//" && !name.isEmpty {
                members.append(ArMember(name: name, data: payload, mode: mode))
            }
            offset = start + size + (size % 2)
        }
        return members
    }

    static func writeAr(_ members: [ArMember]) -> Data {
        var out = Data("!<arch>\n".utf8)
        for m in members {
            var name = m.name
            if !name.hasSuffix("/") { name += "/" }
            func pad(_ s: String, _ width: Int) -> String {
                s.count >= width ? String(s.prefix(width))
                    : s + String(repeating: " ", count: width - s.count)
            }
            let header = pad(name, 16) + pad("0", 12) + pad("0", 6) + pad("0", 6)
                + pad(String(m.mode, radix: 8), 8) + pad(String(m.data.count), 10) + "`\n"
            out.append(Data(header.utf8))
            out.append(m.data)
            if m.data.count % 2 == 1 { out.append(Data([0x0A])) }
        }
        return out
    }

    // MARK: tar read

    static func parseTar(_ data: Data) throws -> [TarEntry] {
        let bytes = [UInt8](data)
        var entries: [TarEntry] = []
        var offset = 0
        var longName: String?
        var paxPath: String?
        while offset + 512 <= bytes.count {
            let block = Array(bytes[offset..<(offset + 512)])
            if block.allSatisfy({ $0 == 0 }) { break }
            func str(_ r: Range<Int>) -> String {
                let slice = block[r]
                let end = slice.firstIndex(of: 0) ?? slice.endIndex
                return String(decoding: slice[..<end], as: UTF8.self)
            }
            func octal(_ r: Range<Int>) -> Int {
                let s = str(r).trimmingCharacters(in: .whitespaces)
                return Int(s, radix: 8) ?? 0
            }
            var name = str(0..<100)
            let prefix = str(345..<500)
            if !prefix.isEmpty { name = prefix + "/" + name }
            let mode = octal(100..<108)
            let size = octal(124..<136)
            let type = block[156]
            let link = str(157..<257)
            let start = offset + 512
            guard start + size <= bytes.count else { throw DebError.badTar(name) }
            let payload = Data(bytes[start..<(start + size)])
            offset = start + ((size + 511) / 512) * 512

            switch type {
            case 0x4C: // 'L' GNU longname
                longName = String(decoding: payload, as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
            case 0x78: // 'x' pax extended header
                if let text = String(data: payload, encoding: .utf8) {
                    for record in text.split(separator: "\n") {
                        if let eq = record.firstIndex(of: "="),
                           record[..<eq].hasSuffix("path") {
                            paxPath = String(record[record.index(after: eq)...])
                        }
                    }
                }
            case 0x67: // 'g' global pax, ignore
                break
            default:
                let path = paxPath ?? longName ?? name
                longName = nil; paxPath = nil
                guard !path.isEmpty else { continue }
                entries.append(TarEntry(
                    path: path, data: payload, mode: mode == 0 ? 0o644 : mode,
                    isDirectory: type == 0x35 || path.hasSuffix("/"),
                    linkName: type == 0x32 ? link : nil, typeFlag: type))
            }
        }
        return entries
    }

    // MARK: tar write

    static func writeTar(_ entries: [TarEntry]) -> Data {
        var out = Data()
        for e in entries {
            var path = e.path
            if e.isDirectory && !path.hasSuffix("/") { path += "/" }
            var name = path
            var prefix = ""
            if path.utf8.count > 100 {
                // split into prefix/name at a slash that fits ustar limits
                let parts = path.split(separator: "/", omittingEmptySubsequences: false)
                var splitOK = false
                for i in 1..<parts.count {
                    let pre = parts[..<i].joined(separator: "/")
                    let rest = parts[i...].joined(separator: "/")
                    if pre.utf8.count <= 155 && rest.utf8.count <= 100 {
                        prefix = pre; name = rest; splitOK = true; break
                    }
                }
                if !splitOK { name = String(path.suffix(100)) }
            }
            var block = [UInt8](repeating: 0, count: 512)
            func put(_ s: String, at offset: Int, width: Int) {
                let b = Array(s.utf8.prefix(width))
                block.replaceSubrange(offset..<(offset + b.count), with: b)
            }
            func putOctal(_ v: Int, at offset: Int, width: Int) {
                let s = String(v, radix: 8)
                let padded = String(repeating: "0", count: max(0, width - 1 - s.count)) + s
                put(padded, at: offset, width: width - 1)
            }
            put(name, at: 0, width: 100)
            putOctal(e.mode, at: 100, width: 8)
            putOctal(0, at: 108, width: 8)
            putOctal(0, at: 116, width: 8)
            putOctal(e.isDirectory || e.linkName != nil ? 0 : e.data.count, at: 124, width: 12)
            putOctal(0, at: 136, width: 12)
            for i in 148..<156 { block[i] = 0x20 }
            block[156] = e.isDirectory ? 0x35 : (e.linkName != nil ? 0x32 : 0x30)
            if let link = e.linkName { put(link, at: 157, width: 100) }
            put("ustar", at: 257, width: 6)
            put("00", at: 263, width: 2)
            put("root", at: 265, width: 32)
            put("root", at: 297, width: 32)
            if !prefix.isEmpty { put(prefix, at: 345, width: 155) }
            let checksum = block.reduce(0) { $0 + Int($1) }
            put(String(checksum, radix: 8), at: 148, width: 6)
            block[154] = 0; block[155] = 0x20
            out.append(contentsOf: block)
            if !e.isDirectory && e.linkName == nil {
                out.append(e.data)
                let padCount = (512 - (e.data.count % 512)) % 512
                out.append(Data(repeating: 0, count: padCount))
            }
        }
        out.append(Data(repeating: 0, count: 1024))
        return out
    }

    // MARK: deb unpack / repack

    struct Unpacked {
        var control: [TarEntry]
        var data: [TarEntry]
    }

    static func unpack(_ deb: Data) throws -> Unpacked {
        let members = try parseAr(deb)
        guard let controlMember = members.first(where: { $0.name.hasPrefix("control.tar") }) else {
            throw DebError.missingMember("control.tar")
        }
        guard let dataMember = members.first(where: { $0.name.hasPrefix("data.tar") }) else {
            throw DebError.missingMember("data.tar")
        }
        let controlTar = try ArchiveCompression.decompress(controlMember.data, filename: controlMember.name)
        let dataTar = try ArchiveCompression.decompress(dataMember.data, filename: dataMember.name)
        return Unpacked(control: try parseTar(controlTar), data: try parseTar(dataTar))
    }

    /// Repack as gzip-compressed control/data (widely accepted).
    static func repack(control: [TarEntry], data: [TarEntry]) throws -> Data {
        let controlGz = try ArchiveCompression.gzip(writeTar(control))
        let dataGz = try ArchiveCompression.gzip(writeTar(data))
        return writeAr([
            ArMember(name: "debian-binary", data: Data("2.0\n".utf8), mode: 0o100644),
            ArMember(name: "control.tar.gz", data: controlGz, mode: 0o100644),
            ArMember(name: "data.tar.gz", data: dataGz, mode: 0o100644),
        ])
    }
}
