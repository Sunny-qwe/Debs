import Foundation
import Security

enum AppSettings {
    static var nameByPlugin: Bool {
        get { UserDefaults.standard.object(forKey: "nameByPlugin") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "nameByPlugin") }
    }
    static var uploadDir: String {
        get { UserDefaults.standard.string(forKey: "uploadDir") ?? "debs" }
        set { UserDefaults.standard.set(newValue, forKey: "uploadDir") }
    }
    static var ghUser: String {
        get { UserDefaults.standard.string(forKey: "ghUser") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "ghUser") }
    }
    static var ghRepo: String {
        get { UserDefaults.standard.string(forKey: "ghRepo") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "ghRepo") }
    }
}

enum Keychain {
    private static let service = "com.sunnyqwe.debs.github"
    private static let account = "pat"
    static func save(_ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
    static func delete() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
    }
}

enum GitHubUploader {
    /// Upload a .deb into the bound GitHub-hosted repo via Contents API.
    static func upload(file: URL) async throws -> String {
        let user = AppSettings.ghUser, repo = AppSettings.ghRepo, token = Keychain.load()
        guard !user.isEmpty, !repo.isEmpty, !token.isEmpty else {
            throw DebError.io("尚未绑定 GitHub 仓库")
        }
        let dir = AppSettings.uploadDir.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let path = (dir.isEmpty ? "" : dir + "/") + file.lastPathComponent
        let api = "https://api.github.com/repos/\(user)/\(repo)/contents/\(path)"
        guard let url = URL(string: api) else { throw DebError.io("仓库地址无效") }
        var sha: String?
        var get = URLRequest(url: url)
        get.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        get.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let (data, resp) = try? await URLSession.shared.data(for: get),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            sha = obj["sha"] as? String
        }
        let content = try Data(contentsOf: file).base64EncodedString()
        var body: [String: Any] = ["message": "Upload \(file.lastPathComponent) via Debs",
                                   "content": content]
        if let sha { body["sha"] = sha }
        var put = URLRequest(url: url)
        put.httpMethod = "PUT"
        put.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        put.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        put.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: put)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 || code == 201 else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw DebError.io("上传失败（HTTP \(code)）\(msg ?? "")")
        }
        return path
    }
}
