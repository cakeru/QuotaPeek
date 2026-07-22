import Foundation

enum CodexLocalStatsScanner {
    private struct Price {
        let input: Double
        let cachedInput: Double
        let output: Double
    }

    private struct Totals {
        var tokens = 0
        var cost = 0.0
    }

    static func fetch(now: Date = Date()) async -> ProviderLocalStats? {
        await Task.detached(priority: .utility) { scan(now: now) }.value
    }

    static func scan(now: Date, roots: [URL]? = nil) -> ProviderLocalStats? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -29, to: today) else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let scanRoots = roots ?? [
            home.appendingPathComponent(".codex/sessions", isDirectory: true),
            home.appendingPathComponent(".codex/archived_sessions", isDirectory: true),
        ]
        var daily: [Date: Totals] = [:]
        var modelTokens: [String: Int] = [:]
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for root in scanRoots where FileManager.default.fileExists(atPath: root.path) {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles])
            else { continue }
            for case let file as URL in enumerator where file.pathExtension == "jsonl" {
                guard let values = try? file.resourceValues(
                    forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      values.isRegularFile == true,
                      (values.contentModificationDate ?? .distantPast) >= start
                else { continue }
                scanFile(
                    file,
                    start: start,
                    calendar: calendar,
                    formatter: formatter,
                    daily: &daily,
                    modelTokens: &modelTokens)
            }
        }

        guard !daily.isEmpty else { return nil }
        let days = (0..<30).compactMap { offset -> LocalActivityDay? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let value = daily[date] ?? Totals()
            return LocalActivityDay(date: date, tokens: value.tokens, estimatedCost: value.cost)
        }
        let todayValue = daily[today] ?? Totals()
        let thirtyTokens = days.reduce(0) { $0 + $1.tokens }
        let thirtyCost = days.reduce(0) { $0 + $1.estimatedCost }
        return ProviderLocalStats(
            todayTokens: todayValue.tokens,
            thirtyDayTokens: thirtyTokens,
            todayCost: todayValue.cost,
            thirtyDayCost: thirtyCost,
            daily: days,
            topModel: modelTokens.max(by: { $0.value < $1.value })?.key)
    }

    private static func scanFile(
        _ url: URL,
        start: Date,
        calendar: Calendar,
        formatter: ISO8601DateFormatter,
        daily: inout [Date: Totals],
        modelTokens: inout [String: Int]
    ) {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return }
        var model = "unknown"
        for line in contents.split(separator: "\n") {
            guard line.contains(#""type":"turn_context""#)
                    || line.contains(#""type":"token_count""#)
            else { continue }
            guard let data = line.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = root["payload"] as? [String: Any]
            else { continue }
            if root["type"] as? String == "turn_context",
               let value = payload["model"] as? String,
               !value.isEmpty
            {
                model = normalizedModel(value)
                continue
            }
            guard root["type"] as? String == "event_msg",
                  payload["type"] as? String == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let usage = info["last_token_usage"] as? [String: Any],
                  let timestamp = root["timestamp"] as? String,
                  let date = formatter.date(from: timestamp),
                  date >= start
            else { continue }

            let input = integer(usage["input_tokens"])
            let cached = min(input, integer(usage["cached_input_tokens"]))
            let output = integer(usage["output_tokens"])
            let tokens = input + output
            guard tokens > 0 else { continue }
            let day = calendar.startOfDay(for: date)
            var totals = daily[day] ?? Totals()
            totals.tokens += tokens
            if let price = price(for: model) {
                totals.cost += (Double(input - cached) * price.input
                    + Double(cached) * price.cachedInput
                    + Double(output) * price.output) / 1_000_000
            }
            daily[day] = totals
            modelTokens[model, default: 0] += tokens
        }
    }

    private static func integer(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? Int(value as? String ?? "") ?? 0
    }

    private static func normalizedModel(_ value: String) -> String {
        value == "codex-auto-review" ? "gpt-5.6-sol" : value
    }

    private static func price(for model: String) -> Price? {
        if model.contains("gpt-5.6-sol") || model == "gpt-5.6" {
            return Price(input: 5, cachedInput: 0.5, output: 30)
        }
        if model.contains("gpt-5.6-terra") {
            return Price(input: 2.5, cachedInput: 0.25, output: 15)
        }
        if model.contains("gpt-5.6-luna") {
            return Price(input: 1, cachedInput: 0.1, output: 6)
        }
        if model.contains("gpt-5.5") {
            return Price(input: 5, cachedInput: 0.5, output: 30)
        }
        if model.contains("gpt-5") {
            return Price(input: 1.25, cachedInput: 0.125, output: 10)
        }
        return nil
    }
}
