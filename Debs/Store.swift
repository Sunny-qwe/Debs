import Foundation
import Combine

struct RepoSource: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: String
    var label: String = ""
    var displayName: String {
        label.isEmpty ? (URL(string: url)?.host ?? url) : label
    }
    var baseURL: URL? {
        var s = url.trimmingCharacters(in: .whitespaces)
        if !s.hasSuffix("/") { s += "/" }
        return URL(string: s)
    }
}

@MainActor
final class RepoStore: ObservableObject {
    @Published var sources: [RepoSource] = []
    private let key = "repoSources.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([RepoSource].self, from: data) {
            sources = decoded
        } else {
            sources = []
        }
    }

    func add(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if !s.contains("://") { s = "https://" + s }
        if !s.hasSuffix("/") { s += "/" }
        guard URL(string: s) != nil,
              !sources.contains(where: { $0.url == s }) else { return }
        sources.append(RepoSource(url: s))
        save()
    }

    func remove(at offsets: IndexSet) {
        sources.remove(atOffsets: offsets)
        save()
    }

    func move(from: IndexSet, to: Int) {
        sources.move(fromOffsets: from, toOffset: to)
        save()
    }

    func remove(ids: Set<UUID>) {
        sources.removeAll { ids.contains($0.id) }
        save()
    }

    func setLabel(_ label: String, for id: UUID) {
        if let i = sources.firstIndex(where: { $0.id == id }) {
            sources[i].label = label
            save()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sources) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

enum APTClient {
    static func fetchRelease(base: URL) async -> [String: String] {
        guard let url = URL(string: "Release", relativeTo: base),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [:] }
        return APTParser.parseRelease(data)
    }

    /// Try compressed indexes first (xz, gz), then plain.
    /// bzip2-only repos are not supported (no framework decoder).
    static func fetchPackages(base: URL) async throws -> [APTPackage] {
        var lastError: Error = DebError.io("无法获取 Packages 索引")
        for name in ["Packages.xz", "Packages.gz", "Packages"] {
            guard let url = URL(string: name, relativeTo: base) else { continue }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                let raw = try ArchiveCompression.decompress(data, filename: name)
                let packages = APTParser.parsePackages(raw)
                if !packages.isEmpty { return packages }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    @MainActor static func download(_ package: APTPackage, base: URL, downloader: FileDownloader) async throws -> URL {
        guard let url = URL(string: package.filename, relativeTo: base) else {
            throw DebError.io("下载地址无效")
        }
        let (temp, response) = try await downloader.download(from: url, expectedSize: package.size)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw DebError.io("下载失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
        }
        let dir = FileStore.downloadsDir
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rawName = (package.filename as NSString).lastPathComponent
        let name: String
        if AppSettings.nameByPlugin {
            let safe = package.name.replacingOccurrences(of: "/", with: "-")
            name = "\(safe)-\(package.version).deb"
        } else {
            name = rawName.isEmpty ? "\(package.package).deb" : rawName
        }
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: temp, to: dest)
        return dest
    }
}

enum FileStore {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var downloadsDir: URL { documents.appendingPathComponent("Downloads", isDirectory: true) }
    static var extractedDir: URL { documents.appendingPathComponent("Extracted", isDirectory: true) }
    static var repackedDir: URL { documents.appendingPathComponent("Repacked", isDirectory: true) }

    static func list(_ dir: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey])) ?? []
        return items.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func sizeText(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if values?.isDirectory == true { return "文件夹" }
        let size = Int64(values?.fileSize ?? 0)
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    /// Extract tar entries under `root`, guarding against path traversal.
    static func extract(_ entries: [TarEntry], to root: URL) throws {
        let fm = FileManager.default
        for entry in entries {
            var rel = entry.path
            while rel.hasPrefix("./") { rel = String(rel.dropFirst(2)) }
            if rel.hasPrefix("/") { rel = String(rel.dropFirst()) }
            guard !rel.isEmpty, !rel.split(separator: "/").contains("..") else { continue }
            let dest = root.appendingPathComponent(rel)
            if entry.isDirectory {
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            } else if let link = entry.linkName {
                try fm.createDirectory(at: dest.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                try? fm.removeItem(at: dest)
                try fm.createSymbolicLink(atPath: dest.path, withDestinationPath: link)
            } else {
                try fm.createDirectory(at: dest.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                try entry.data.write(to: dest)
                try? fm.setAttributes([.posixPermissions: entry.mode], ofItemAtPath: dest.path)
            }
        }
    }

    /// Read a directory tree back into tar entries (for repacking).
    static func collectEntries(root: URL, prefix: String) -> [TarEntry] {
        let fm = FileManager.default
        var entries: [TarEntry] = []
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        for case let url as URL in walker {
            let rel = String(url.path.dropFirst(root.path.count + 1))
            let path = prefix + rel
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let mode = (attrs?[.posixPermissions] as? Int) ?? 0o644
            if let link = try? fm.destinationOfSymbolicLink(atPath: url.path) {
                entries.append(TarEntry(path: path, data: Data(), mode: 0o777,
                                        isDirectory: false, linkName: link, typeFlag: 0x32))
            } else if isDir.boolValue {
                entries.append(TarEntry(path: path, data: Data(), mode: mode,
                                        isDirectory: true, linkName: nil, typeFlag: 0x35))
            } else {
                let data = (try? Data(contentsOf: url)) ?? Data()
                entries.append(TarEntry(path: path, data: data, mode: mode,
                                        isDirectory: false, linkName: nil, typeFlag: 0x30))
            }
        }
        return entries.sorted { $0.path < $1.path }
    }
}

// MARK: - 软件源 (AltStore-style source.json), separate from APT 越狱源

struct AppSourceEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: String
    var name: String = ""
    var displayName: String { name.isEmpty ? (URL(string: url)?.host ?? url) : name }
}

struct AltApp: Identifiable, Hashable {
    var id: String { name + "|" + bundleIdentifier + "|" + version + "|" + downloadURL }
    var name: String
    var bundleIdentifier: String
    var developerName: String
    var subtitle: String
    var descriptionText: String
    var iconURL: String
    var version: String
    var downloadURL: String
    var size: Int64
}

extension RepoStore {
    // Stored separately from APT sources (different UserDefaults key).
    var appSources: [AppSourceEntry] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "appSources.v1"),
                  let decoded = try? JSONDecoder().decode([AppSourceEntry].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "appSources.v1")
            }
            objectWillChange.send()
        }
    }

    func addAppSource(_ raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if !s.contains("://") { s = "https://" + s }
        guard URL(string: s) != nil,
              !appSources.contains(where: { $0.url == s }) else { return }
        appSources.append(AppSourceEntry(url: s))
    }

    func removeAppSources(at offsets: IndexSet) {
        var list = appSources
        list.remove(atOffsets: offsets)
        appSources = list
    }

    func setAppSourceName(_ name: String, for id: UUID) {
        var list = appSources
        if let i = list.firstIndex(where: { $0.id == id }) {
            list[i].name = name
            appSources = list
        }
    }
}

enum AltStoreClient {
    /// Fetch and parse an AltStore/SideStore source.json.
    /// Supports both the modern `versions` array and legacy flat fields.
    static func fetch(url: URL) async throws -> (name: String, apps: [AltApp]) {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw DebError.io("软件源加载失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DebError.io("软件源格式不正确")
        }
        let sourceName = root["name"] as? String ?? ""
        var apps: [AltApp] = []
        for raw in (root["apps"] as? [[String: Any]] ?? []) {
            let versions = raw["versions"] as? [[String: Any]] ?? []
            let latest = versions.first ?? [:]
            let download = (latest["downloadURL"] as? String)
                ?? (raw["downloadURL"] as? String) ?? ""
            guard !download.isEmpty else { continue }
            apps.append(AltApp(
                name: raw["name"] as? String ?? "未知应用",
                bundleIdentifier: raw["bundleIdentifier"] as? String ?? "",
                developerName: raw["developerName"] as? String ?? "",
                subtitle: raw["subtitle"] as? String ?? "",
                descriptionText: raw["localizedDescription"] as? String ?? "",
                iconURL: raw["iconURL"] as? String ?? "",
                version: (latest["version"] as? String)
                    ?? (raw["version"] as? String) ?? "",
                downloadURL: download,
                size: (latest["size"] as? NSNumber)?.int64Value
                    ?? (raw["size"] as? NSNumber)?.int64Value ?? 0))
        }
        return (sourceName, apps)
    }

    @MainActor static func downloadIPA(_ app: AltApp, downloader: FileDownloader) async throws -> URL {
        guard let url = URL(string: app.downloadURL) else {
            throw DebError.io("下载地址无效")
        }
        let (temp, response) = try await downloader.download(from: url, expectedSize: app.size)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw DebError.io("下载失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
        }
        let dir = FileStore.downloadsDir
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let rawName = url.lastPathComponent
        let name = rawName.lowercased().hasSuffix(".ipa") && !rawName.isEmpty
            ? rawName
            : "\(app.name.replacingOccurrences(of: "/", with: "-"))-\(app.version).ipa"
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: temp, to: dest)
        return dest
    }
}
