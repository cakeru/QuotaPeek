import Foundation

enum ClaudeLocalStatsScanner {
    private struct Totals { var tokens = 0; var cost = 0.0 }
    private struct Price {
        let input: Double
        let fiveMinuteWrite: Double
        let oneHourWrite: Double
        let cacheRead: Double
        let output: Double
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
            home.appendingPathComponent(".claude/projects", isDirectory: true),
            home.appendingPathComponent("Library/Application Support/Claude/local-agent-mode-sessions", isDirectory: true),
        ]
        var daily: [Date: Totals] = [:]
        var modelTokens: [String: Int] = [:]
        var seenMessageIDs = Set<String>()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        for root in scanRoots where FileManager.default.fileExists(atPath: root.path) {
            guard let files = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles])
            else { continue }
            for case let file as URL in files where file.pathExtension == "jsonl" {
                guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      values.isRegularFile == true,
                      (values.contentModificationDate ?? .distantPast) >= start
                else { continue }
                scanFile(file, start: start, calendar: calendar, formatter: formatter,
                         daily: &daily, modelTokens: &modelTokens, seenMessageIDs: &seenMessageIDs)
            }
        }
        return makeStats(daily: daily, modelTokens: modelTokens, start: start, today: today, calendar: calendar)
    }

    private static func scanFile(
        _ url: URL, start: Date, calendar: Calendar, formatter: ISO8601DateFormatter,
        daily: inout [Date: Totals], modelTokens: inout [String: Int],
        seenMessageIDs: inout Set<String>
    ) {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else { return }
        for line in contents.split(separator: "\n") where line.contains(#""type":"assistant""#) {
            guard let data = line.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  root["type"] as? String == "assistant",
                  let timestamp = root["timestamp"] as? String,
                  let date = formatter.date(from: timestamp), date >= start,
                  let message = root["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any]
            else { continue }
            let messageID = message["id"] as? String ?? root["uuid"] as? String ?? ""
            guard !messageID.isEmpty, seenMessageIDs.insert(messageID).inserted else { continue }
            let model = message["model"] as? String ?? "unknown"
            let input = integer(usage["input_tokens"])
            let output = integer(usage["output_tokens"])
            let cacheRead = integer(usage["cache_read_input_tokens"])
            let cacheWrite = integer(usage["cache_creation_input_tokens"])
            let cacheCreation = usage["cache_creation"] as? [String: Any]
            let oneHourWrite = min(cacheWrite, integer(cacheCreation?["ephemeral_1h_input_tokens"]))
            let fiveMinuteWrite = max(0, cacheWrite - oneHourWrite)
            let tokens = input + output + cacheRead + cacheWrite
            guard tokens > 0 else { continue }
            let day = calendar.startOfDay(for: date)
            var value = daily[day] ?? Totals()
            value.tokens += tokens
            if let price = price(for: model, date: date) {
                value.cost += (Double(input) * price.input
                    + Double(fiveMinuteWrite) * price.fiveMinuteWrite
                    + Double(oneHourWrite) * price.oneHourWrite
                    + Double(cacheRead) * price.cacheRead
                    + Double(output) * price.output) / 1_000_000
            }
            daily[day] = value
            modelTokens[model, default: 0] += tokens
        }
    }

    private static func makeStats(
        daily: [Date: Totals], modelTokens: [String: Int], start: Date, today: Date,
        calendar: Calendar
    ) -> ProviderLocalStats? {
        guard !daily.isEmpty else { return nil }
        let days = (0..<30).compactMap { offset -> LocalActivityDay? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let value = daily[date] ?? Totals()
            return LocalActivityDay(date: date, tokens: value.tokens, estimatedCost: value.cost)
        }
        let todayValue = daily[today] ?? Totals()
        return ProviderLocalStats(
            todayTokens: todayValue.tokens,
            thirtyDayTokens: days.reduce(0) { $0 + $1.tokens },
            todayCost: todayValue.cost,
            thirtyDayCost: days.reduce(0) { $0 + $1.estimatedCost },
            daily: days,
            topModel: modelTokens.max(by: { $0.value < $1.value })?.key)
    }

    private static func integer(_ value: Any?) -> Int {
        (value as? NSNumber)?.intValue ?? Int(value as? String ?? "") ?? 0
    }

    private static func price(for model: String, date: Date) -> Price? {
        let lower = model.lowercased()
        if lower.contains("sonnet-5") {
            let cutoff = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 9, day: 1))!
            let input = date < cutoff ? 2.0 : 3.0
            let output = date < cutoff ? 10.0 : 15.0
            return Price(input: input, fiveMinuteWrite: input * 1.25,
                         oneHourWrite: input * 2, cacheRead: input * 0.1, output: output)
        }
        if lower.contains("opus-4") {
            return Price(input: 5, fiveMinuteWrite: 6.25, oneHourWrite: 10, cacheRead: 0.5, output: 25)
        }
        if lower.contains("sonnet-4") {
            return Price(input: 3, fiveMinuteWrite: 3.75, oneHourWrite: 6, cacheRead: 0.3, output: 15)
        }
        if lower.contains("haiku-4") {
            return Price(input: 1, fiveMinuteWrite: 1.25, oneHourWrite: 2, cacheRead: 0.1, output: 5)
        }
        return nil
    }
}
