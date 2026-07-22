import Foundation

enum ClaudeWebSessionReaderError: LocalizedError, Sendable {
    case organizationUnavailable
    case sessionUnavailable

    var errorDescription: String? {
        switch self {
        case .organizationUnavailable:
            "Claude returned no usable organization for this web session."
        case .sessionUnavailable:
            "No active Claude web session was found in Chrome's Default profile."
        }
    }
}

struct ClaudeWebSessionSnapshot: Equatable, Sendable {
    let windows: [UsageWindow]
    let email: String?
    let sourceDescription: String
}

enum ClaudeWebSessionReader {
    static func fetch() async throws -> ClaudeWebSessionSnapshot {
        let cookies = try await SecureSessionSupport.readChromeCookies(
            hosts: ["claude.ai", ".claude.ai"], provider: "Claude")
        guard cookies.contains(where: { $0.name == "sessionKey" && !$0.value.isEmpty }) else {
            throw ClaudeWebSessionReaderError.sessionUnavailable
        }
        let headers = [
            "Cookie": SecureSessionSupport.cookieHeader(
                cookies,
                preferredNames: ["sessionKey", "lastActiveOrg", "cf_clearance"]),
            "Accept": "application/json",
            "User-Agent": SecureSessionSupport.chromeUserAgent(),
        ]
        let organizations = try await SecureSessionSupport.request(
            url: URL(string: "https://claude.ai/api/organizations")!,
            headers: headers,
            allowedHost: "claude.ai",
            provider: "Claude")
        let preferredID = cookies.first(where: { $0.name == "lastActiveOrg" })?.value
        let organizationID = try parseOrganizationID(organizations, preferredID: preferredID)
        let usage = try await SecureSessionSupport.request(
            url: URL(string: "https://claude.ai/api/organizations/\(organizationID)/usage")!,
            headers: headers,
            allowedHost: "claude.ai",
            provider: "Claude")
        let account = try? await SecureSessionSupport.request(
            url: URL(string: "https://claude.ai/api/account")!,
            headers: headers,
            allowedHost: "claude.ai",
            provider: "Claude")
        return ClaudeWebSessionSnapshot(
            windows: try ClaudeSessionReader.parseUsage(usage),
            email: account.flatMap(parseEmail),
            sourceDescription: "Opt-in Claude web session · Chrome")
    }

    static func parseOrganizationID(_ data: Data, preferredID: String? = nil) throws -> String {
        guard let organizations = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ClaudeWebSessionReaderError.organizationUnavailable
        }
        let ids = organizations.compactMap { organization -> String? in
            for key in ["uuid", "id"] {
                if let value = organization[key] as? String, !value.isEmpty { return value }
            }
            return nil
        }
        if let preferredID, ids.contains(preferredID) { return preferredID }
        guard let first = ids.first else {
            throw ClaudeWebSessionReaderError.organizationUnavailable
        }
        return first
    }

    private static func parseEmail(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        for key in ["email", "email_address"] {
            if let value = object[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }
}
