import Foundation
import Security

/// Writes each workout as a JSON file in a private GitHub repo you own.
/// The token lives in the iOS Keychain, never in the source or in a file.
final class GitHubSync {

    private let tokenKey = "sidebyside.github.token"
    private let repoKey  = "sidebyside.github.repo"   // "owner/name"
    private let branch   = "main"

    var repo: String {
        get { UserDefaults.standard.string(forKey: repoKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: repoKey) }
    }

    var token: String {
        get { Keychain.read(tokenKey) ?? "" }
        set { newValue.isEmpty ? Keychain.delete(tokenKey) : Keychain.write(tokenKey, newValue) }
    }

    /// Reading a public repo needs no token at all, so the repo name alone is enough
    /// to pull history down. Writing always needs one.
    var canRead: Bool { repo.contains("/") }
    var isConfigured: Bool { !token.isEmpty && repo.contains("/") }

    enum SyncError: LocalizedError {
        case notConfigured
        case http(Int, String)
        case badResponse
        var errorDescription: String? {
            switch self {
            case .notConfigured: return "Add your repo and token in Settings first."
            case .http(let c, let m):
                if c == 401 { return "GitHub rejected the token (401). Check it hasn't expired." }
                if c == 404 { return "Repo not found (404). Check the owner/name and that the token can reach it." }
                return "GitHub returned \(c). \(m)"
            case .badResponse: return "Unexpected response from GitHub."
            }
        }
    }

    private func request(_ path: String, method: String = "GET", body: Data? = nil,
                         writing: Bool = false) throws -> URLRequest {
        guard writing ? isConfigured : canRead else { throw SyncError.notConfigured }
        // An empty path must NOT leave a trailing slash — "repos/owner/name/" is
        // rejected by GitHub, which made the connection test fail while every real
        // call (which always has a path) worked fine.
        let base = "https://api.github.com/repos/\(repo)"
        let full = path.isEmpty ? base : base + "/" + path
        var r = URLRequest(url: URL(string: full)!)
        r.httpMethod = method
        if !token.isEmpty { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        r.httpBody = body
        if body != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return r
    }

    private func send(_ r: URLRequest) async throws -> Data {
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard let http = resp as? HTTPURLResponse else { throw SyncError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String ?? ""
            throw SyncError.http(http.statusCode, msg)
        }
        return data
    }

    /// Current blob SHA, if the file already exists. GitHub needs it to replace a file.
    private func sha(path: String) async -> String? {
        guard let r = try? request("contents/\(path)?ref=\(branch)") else { return nil }
        guard let data = try? await send(r),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return o["sha"] as? String
    }

    func put(path: String, contents: Data, message: String) async throws {
        var body: [String: Any] = [
            "message": message,
            "content": contents.base64EncodedString(),
            "branch": branch
        ]
        if let existing = await sha(path: path) { body["sha"] = existing }
        let json = try JSONSerialization.data(withJSONObject: body)
        _ = try await send(try request("contents/\(path)", method: "PUT", body: json, writing: true))
    }

    /// Remove a file from the repo. Returns true if it's gone — including when it was
    /// already absent, since the goal is "not there" rather than "I deleted it".
    @discardableResult
    func remove(path: String, message: String) async -> Bool {
        guard isConfigured else { return false }
        guard let existing = await sha(path: path) else { return true }   // already gone
        let body: [String: Any] = ["message": message, "sha": existing, "branch": branch]
        guard let json = try? JSONSerialization.data(withJSONObject: body) else { return false }
        do {
            _ = try await send(try request("contents/\(path)", method: "DELETE",
                                           body: json, writing: true))
            return true
        } catch {
            return false
        }
    }

    func get(path: String) async throws -> Data {
        var r = try request("contents/\(path)?ref=\(branch)")
        r.setValue("application/vnd.github.raw", forHTTPHeaderField: "Accept")
        return try await send(r)
    }

    func list(path: String) async throws -> [String] {
        let data = try await send(try request("contents/\(path)?ref=\(branch)"))
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.compactMap { $0["name"] as? String }
    }

    /// Cheap credential check for the Settings screen.
    func verify() async throws -> String {
        let data = try await send(try request(""))
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let full = o["full_name"] as? String else { throw SyncError.badResponse }
        let isPrivate = (o["private"] as? Bool) ?? false
        return "\(full) — \(isPrivate ? "private" : "public, anyone can read it")"
    }
}

// MARK: - Keychain

enum Keychain {
    static func write(_ key: String, _ value: String) {
        delete(key)
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func read(_ key: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(_ key: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(q as CFDictionary)
    }
}
