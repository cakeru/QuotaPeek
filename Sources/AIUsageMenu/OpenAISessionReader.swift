import Foundation

enum OpenAISessionReaderError: LocalizedError, Sendable {
    case credentialsUnavailable
    case credentialsExpired
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .credentialsUnavailable:
            "No usable Codex credential was found. Sign in to the ChatGPT app or Codex again."
        case .credentialsExpired:
            "The local Codex access token is expired. Sign in to Codex again."
        case .invalidResponse:
            "ChatGPT returned an unexpected usage response."
        }
    }
}

struct OpenAISessionSnapshot: Equatable, Sendable {
    let windows: [UsageWindow]
    let plan: String?
    let sourceDescription: String
}

enum OpenAISessionReader {
    private struct AuthFile: Decodable {
        struct Tokens: Decodable {
            let accessToken: String
            let accountID: String?

            enum CodingKeys: String, CodingKey {
                case accessToken = "access_token"
                case accountID = "account_id"
            }
        }

        let tokens: Tokens
    }

    static func fetch() async throws -> OpenAISessionSnapshot {
        let credential = try readCredential()
        var headers = [
            "Authorization": "Bearer \(credential.accessToken)",
            "Accept": "application/json",
        ]
        if let accountID = credential.accountID, !accountID.isEmpty {
            headers["ChatGPT-Account-Id"] = accountID
        }
        let data = try await SecureSessionSupport.request(
            url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!,
            headers: headers,
            allowedHost: "chatgpt.com",
            provider: "ChatGPT")
        let parsed = try parseUsage(data)
        return OpenAISessionSnapshot(
            windows: parsed.windows,
            plan: parsed.plan,
            sourceDescription: "Codex OAuth fallback")
    }

    static func parseUsage(_ data: Data) throws -> (windows: [UsageWindow], plan: String?) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rateLimit = dictionary(root["rate_limit"] ?? root["rateLimit"])
        else { throw OpenAISessionReaderError.invalidResponse }

        let definitions = [
            ("primary_window", "primaryWindow", "Session"),
            ("secondary_window", "secondaryWindow", "Weekly"),
        ]
        let windows = definitions.compactMap { snakeKey, camelKey, label -> UsageWindow? in
            guard let value = dictionary(rateLimit[snakeKey] ?? rateLimit[camelKey]),
                  let usedPercent = number(value["used_percent"] ?? value["usedPercent"])
            else { return nil }
            return UsageWindow(
                id: "openai-session-\(snakeKey)",
                label: label,
                usedPercent: usedPercent,
                resetsAt: unixDate(value["reset_at"] ?? value["resetAt"]),
                resetDescription: nil)
        }
        guard !windows.isEmpty else { throw OpenAISessionReaderError.invalidResponse }
        return (windows, root["plan_type"] as? String ?? root["planType"] as? String)
    }

    private static func readCredential() throws -> (accessToken: String, accountID: String?) {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw OpenAISessionReaderError.credentialsUnavailable
        }
        try SecureSessionSupport.validateCredentialFile(url)
        let auth = try JSONDecoder().decode(AuthFile.self, from: Data(contentsOf: url))
        guard !auth.tokens.accessToken.isEmpty else {
            throw OpenAISessionReaderError.credentialsUnavailable
        }
        if let expiry = jwtExpiry(auth.tokens.accessToken), expiry <= Date().addingTimeInterval(60) {
            throw OpenAISessionReaderError.credentialsExpired
        }
        return (auth.tokens.accessToken, auth.tokens.accountID)
    }

    private static func jwtExpiry(_ token: String) -> Date? {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3,
              let data = Data(base64URL: String(segments[1])),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let expiry = number(object["exp"])
        else { return nil }
        return Date(timeIntervalSince1970: expiry)
    }

    private static func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func unixDate(_ value: Any?) -> Date? {
        guard let seconds = number(value), seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}

private extension Data {
    init?(base64URL value: String) {
        var base64 = value.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        self.init(base64Encoded: base64)
    }
}
