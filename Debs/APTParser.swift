import Foundation

/// One package stanza from an APT `Packages` index.
struct APTPackage: Identifiable, Hashable {
    var fields: [String: String]
    var id: String { "\(package)|\(version)|\(architecture)|\(filename)" }
    var package: String { fields["Package"] ?? "" }
    var name: String { fields["Name"] ?? package }
    var version: String { fields["Version"] ?? "" }
    var architecture: String { fields["Architecture"] ?? "" }
    var filename: String { fields["Filename"] ?? "" }
    var descriptionText: String { fields["Description"] ?? "" }
    var author: String { fields["Author"] ?? fields["Maintainer"] ?? "" }
    var section: String { fields["Section"] ?? "" }
    var icon: String? { fields["Icon"] }
    var size: Int64 { Int64(fields["Size"] ?? "") ?? 0 }
}

enum APTParser {
    /// Decode index bytes. APT indexes are UTF-8; servers often send no
    /// charset (application/octet-stream), and guessing Latin-1 is exactly
    /// what turns Chinese names into mojibake. Always decode as UTF-8,
    /// lossily (a few repos contain a truncated multi-byte char).
    static func decode(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self)
    }

    /// Parse deb822 stanzas, de-duplicating exact repeats
    /// (same Package+Version, e.g. arm/arm64 variants).
    static func parsePackages(_ data: Data) -> [APTPackage] {
        parsePackages(decode(data))
    }

    static func parsePackages(_ text: String) -> [APTPackage] {
        var result: [APTPackage] = []
        var seen = Set<String>()
        var fields: [String: String] = [:]
        var lastKey: String?

        func flush() {
            guard let pkg = fields["Package"], !pkg.isEmpty else {
                fields = [:]; lastKey = nil; return
            }
            let p = APTPackage(fields: fields)
            if seen.insert("\(p.package)|\(p.version)").inserted { result.append(p) }
            fields = [:]; lastKey = nil
        }

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.isEmpty { flush(); continue }
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                if let k = lastKey {
                    fields[k, default: ""] += "\n" + line.dropFirst()
                }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            fields[key] = value
            lastKey = key
        }
        flush()
        return result
    }

    /// Parse a `Release` file into fields (first stanza).
    static func parseRelease(_ data: Data) -> [String: String] {
        var fields: [String: String] = [:]
        for rawLine in decode(data).components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.hasPrefix(" ") || line.hasPrefix("\t") { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            if fields[key] == nil { fields[key] = value }
        }
        return fields
    }
}
