import Foundation
import Security

enum ClaudeSessionReaderError: LocalizedError, Sendable {
    case credentialsUnavailable
    case credentialsUnsafe
    case oauthExpired
    case invalidResponse
    case requestFailed(Int)
    case redirectBlocked

    var errorDescription: String? {
        switch self {
        case .credentialsUnavailable: "Claude OAuth credentials were not found."
        case .credentialsUnsafe: "Claude OAuth credentials have unsafe file permissions."
        case .oauthExpired: "Claude OAuth credentials are expired. Sign in to Claude Code again."
        case .invalidResponse: "Claude returned an unexpected usage response."
        case let .requestFailed(status): "Claude session request failed with HTTP \(status)."
        case .redirectBlocked: "Claude attempted a redirect outside the approved provider host."
        }
    }
}

struct ClaudeSessionSnapshot: Equatable, Sendable {
    let windows: [UsageWindow]
    let sourceDescription: String
}

enum ClaudeSessionReader {
    static func fetch() async throws -> ClaudeSessionSnapshot {
        let oauth = try await readOAuthCredential()
        guard oauth.expiresAt > Date().addingTimeInterval(60) else {
            throw ClaudeSessionReaderError.oauthExpired
        }
        let data = try await SecureSessionSupport.request(
            url: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
            headers: [
                "Authorization": "Bearer \(oauth.accessToken)",
                "anthropic-beta": "oauth-2025-04-20",
                "Accept": "application/json",
            ],
            allowedHost: "api.anthropic.com",
            provider: "Claude")
        return ClaudeSessionSnapshot(
            windows: try parseUsage(data),
            sourceDescription: oauth.sourceDescription)
    }

    static func parseUsage(_ data: Data) throws -> [UsageWindow] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeSessionReaderError.invalidResponse
        }
        let lanes: [(String, String)] = [
            ("five_hour", "Session"),
            ("seven_day", "Weekly"),
            ("seven_day_opus", "Opus weekly"),
            ("seven_day_sonnet", "Sonnet weekly"),
            ("seven_day_cowork", "Cowork weekly"),
            ("seven_day_omelette", "Claude Design weekly"),
        ]
        let windows = lanes.compactMap { key, label -> UsageWindow? in
            guard let value = object[key] as? [String: Any],
                  let utilization = number(value["utilization"])
            else { return nil }
            return UsageWindow(
                id: "claude-session-\(key)",
                label: label,
                usedPercent: utilization,
                resetsAt: parseDate(value["resets_at"]),
                resetDescription: nil)
        }
        guard !windows.isEmpty else { throw ClaudeSessionReaderError.invalidResponse }
        return windows
    }

    private struct OAuthFile: Decodable {
        struct Credential: Decodable {
            let accessToken: String
            let expiresAt: Double
        }
        let claudeAiOauth: Credential
    }

    private static func readOAuthCredential() async throws -> (
        accessToken: String,
        expiresAt: Date,
        sourceDescription: String
    ) {
        if let credential = try? await readKeychainCredential() {
            return credential
        }
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/.credentials.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ClaudeSessionReaderError.credentialsUnavailable
        }
        do {
            try SecureSessionSupport.validateCredentialFile(url)
        } catch {
            throw ClaudeSessionReaderError.credentialsUnsafe
        }
        let file = try JSONDecoder().decode(OAuthFile.self, from: Data(contentsOf: url))
        guard !file.claudeAiOauth.accessToken.isEmpty else {
            throw ClaudeSessionReaderError.credentialsUnavailable
        }
        return (
            file.claudeAiOauth.accessToken,
            Date(timeIntervalSince1970: file.claudeAiOauth.expiresAt / 1_000),
            "Claude Code OAuth file")
    }

    private static func readKeychainCredential() async throws -> (
        accessToken: String,
        expiresAt: Date,
        sourceDescription: String
    ) {
        guard let data = await keychainCache.value() else {
            throw ClaudeSessionReaderError.credentialsUnavailable
        }
        let file = try JSONDecoder().decode(OAuthFile.self, from: data)
        guard !file.claudeAiOauth.accessToken.isEmpty else {
            throw ClaudeSessionReaderError.credentialsUnavailable
        }
        return (
            file.claudeAiOauth.accessToken,
            Date(timeIntervalSince1970: file.claudeAiOauth.expiresAt / 1_000),
            "Claude Code OAuth Keychain")
    }

    private static let keychainCache = ClaudeKeychainCredentialCache()

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func parseDate(_ value: Any?) -> Date? {
        guard let string = value as? String else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        return ISO8601DateFormatter().date(from: string)
    }
}

private actor ClaudeKeychainCredentialCache {
    private var attempted = false
    private var cachedData: Data?

    func value() -> Data? {
        if attempted { return cachedData }
        attempted = true
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "Claude Code-credentials",
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              !data.isEmpty
        else { return nil }
        cachedData = data
        return data
    }
}
