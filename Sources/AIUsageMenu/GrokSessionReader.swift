import Foundation

enum GrokSessionReaderError: LocalizedError, Sendable {
    case invalidResponse

    var errorDescription: String? {
        "Grok returned no usable allowance data. Sign in to grok.com in Chrome's Default profile."
    }
}

struct GrokSessionSnapshot: Equatable, Sendable {
    let windows: [UsageWindow]
    let sourceDescription: String
}

enum GrokSessionReader {
    static func fetch() async throws -> GrokSessionSnapshot {
        let cookies = try await SecureSessionSupport.readChromeCookies(
            hosts: ["grok.com", ".grok.com"], provider: "Grok")
        let body = try JSONSerialization.data(withJSONObject: ["modelName": "fast"])
        let data = try await SecureSessionSupport.request(
            url: URL(string: "https://grok.com/rest/rate-limits")!,
            method: "POST",
            headers: [
                "Cookie": SecureSessionSupport.cookieHeader(cookies),
                "Accept": "application/json",
                "Content-Type": "application/json",
                "User-Agent": SecureSessionSupport.chromeUserAgent(),
            ],
            body: body,
            allowedHost: "grok.com",
            provider: "Grok")
        return GrokSessionSnapshot(
            windows: try parseUsage(data),
            sourceDescription: "Opt-in session reader · Grok Fast allowance · Chrome")
    }

    static func parseUsage(_ data: Data, now: Date = Date()) throws -> [UsageWindow] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw GrokSessionReaderError.invalidResponse
        }
        let total = number(root["totalQueries"] ?? root["totalTokens"])
        let remaining = number(root["remainingQueries"] ?? root["remainingTokens"])
        guard let total, total > 0, let remaining else {
            throw GrokSessionReaderError.invalidResponse
        }
        let windowSeconds = number(root["windowSizeSeconds"])
        let waitSeconds = number(root["waitTimeSeconds"])
        let reset = waitSeconds.flatMap { $0 > 0 ? now.addingTimeInterval($0) : nil }
        let allowance = "\(Int(max(0, remaining))) of \(Int(total)) left"
        let windowDescription = windowSeconds.map { " · \(durationDescription($0)) window" } ?? ""
        return [UsageWindow(
            id: "grok-fast-queries",
            label: "Fast queries",
            usedPercent: (total - remaining) / total * 100,
            resetsAt: reset,
            resetDescription: allowance + windowDescription)]
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func durationDescription(_ seconds: Double) -> String {
        let hours = Int((seconds / 3_600).rounded())
        if hours < 24 { return "\(max(1, hours))h" }
        return "\(max(1, Int((Double(hours) / 24).rounded())))d"
    }
}
