import Foundation

enum ProviderParseError: LocalizedError, Sendable {
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case let .invalidResponse(provider):
            "The \(provider) CLI returned an unexpected response."
        }
    }
}

struct CodexSnapshot: Equatable, Sendable {
    let email: String?
    let plan: String?
    let windows: [UsageWindow]
}

enum CodexResponseParser {
    static func parse(_ data: Data) throws -> CodexSnapshot {
        var account: [String: Any]?
        var rateLimits: [String: Any]?

        for line in data.split(separator: 0x0A) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)),
                  let response = object as? [String: Any],
                  let id = (response["id"] as? NSNumber)?.intValue,
                  let result = response["result"] as? [String: Any]
            else { continue }

            if id == 2 {
                account = result["account"] as? [String: Any]
            } else if id == 3 {
                rateLimits = (result["rateLimits"] as? [String: Any]) ?? result
            }
        }

        guard account != nil || rateLimits != nil else {
            throw ProviderParseError.invalidResponse("Codex")
        }

        var windows: [UsageWindow] = []
        for (key, fallback) in [("primary", "Session"), ("secondary", "Weekly")] {
            guard let value = rateLimits?[key] as? [String: Any],
                  let used = number(value["usedPercent"])
            else { continue }
            let minutes = (value["windowDurationMins"] as? NSNumber)?.intValue
            windows.append(UsageWindow(
                id: key,
                label: label(fallback: fallback, minutes: minutes),
                usedPercent: used,
                resetsAt: number(value["resetsAt"]).map(Date.init(timeIntervalSince1970:)),
                resetDescription: nil))
        }

        return CodexSnapshot(
            email: nonEmpty(account?["email"] as? String),
            plan: nonEmpty(account?["planType"] as? String)
                ?? nonEmpty(rateLimits?["planType"] as? String),
            windows: windows)
    }

    private static func label(fallback: String, minutes: Int?) -> String {
        guard let minutes else { return fallback }
        return switch minutes {
        case 1...360: "Session"
        case 361...10_080: "Weekly"
        case 10_081...50_000: "Monthly"
        default: fallback
        }
    }
}

struct ClaudeSnapshot: Equatable, Sendable {
    let loggedIn: Bool
    let email: String?
    let plan: String?
}

enum ClaudeResponseParser {
    static func parse(_ data: Data) throws -> ClaudeSnapshot {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let loggedIn = object["loggedIn"] as? Bool
        else { throw ProviderParseError.invalidResponse("Claude") }
        return ClaudeSnapshot(
            loggedIn: loggedIn,
            email: nonEmpty(object["email"] as? String),
            plan: nonEmpty(object["subscriptionType"] as? String))
    }
}

struct OpenCodeCosts: Equatable, Sendable {
    let fiveHours: Double
    let weekly: Double
    let monthly: Double
}

enum OpenCodeResponseParser {
    static func parse(_ data: Data) throws -> OpenCodeCosts {
        guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let row = rows.first
        else { throw ProviderParseError.invalidResponse("OpenCode") }
        return OpenCodeCosts(
            fiveHours: number(row["five_hours"]) ?? 0,
            weekly: number(row["weekly"]) ?? 0,
            monthly: number(row["monthly"]) ?? 0)
    }
}

private func number(_ value: Any?) -> Double? {
    if let number = value as? NSNumber { return number.doubleValue }
    if let string = value as? String { return Double(string) }
    return nil
}

private func nonEmpty(_ value: String?) -> String? {
    guard let value, !value.isEmpty else { return nil }
    return value
}
