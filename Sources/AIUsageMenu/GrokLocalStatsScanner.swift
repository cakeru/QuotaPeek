import Foundation

enum GrokLocalStatsScanner {
    private struct Totals { var tokens = 0 }

    static func fetch(now: Date = Date()) async -> ProviderLocalStats? {
        await Task.detached(priority: .utility) { scan(now: now) }.value
    }

    static func scan(now: Date, root: URL? = nil) -> ProviderLocalStats? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -29, to: today) else { return nil }
        let sessionsRoot = root ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/sessions", isDirectory: true)
        guard let files = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])
        else { return nil }
        var daily: [Date: Totals] = [:]
        var modelTokens: [String: Int] = [:]
        for case let file as URL in files where file.lastPathComponent == "signals.json" {
            guard let data = try? Data(contentsOf: file),
                  let signal = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tokens = integer(signal["contextTokensUsed"]), tokens > 0
            else { continue }
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey])
            let summary = readSummary(nextTo: file)
            let date = timestamp(in: summary) ?? values?.contentModificationDate ?? .distantPast
            guard date >= start else { continue }
            let day = calendar.startOfDay(for: date)
            daily[day, default: Totals()].tokens += tokens
            let models = signal["modelsUsed"] as? [String]
            let model = models?.last ?? summary?["current_model_id"] as? String ?? "Grok"
            modelTokens[model, default: 0] += tokens
        }
        guard !daily.isEmpty else { return nil }
        let days = (0..<30).compactMap { offset -> LocalActivityDay? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return LocalActivityDay(date: date, tokens: daily[date]?.tokens ?? 0, estimatedCost: 0)
        }
        return ProviderLocalStats(
            todayTokens: daily[today]?.tokens ?? 0,
            thirtyDayTokens: days.reduce(0) { $0 + $1.tokens },
            todayCost: 0,
            thirtyDayCost: 0,
            daily: days,
            topModel: modelTokens.max(by: { $0.value < $1.value })?.key,
            costAvailable: false)
    }

    private static func readSummary(nextTo signal: URL) -> [String: Any]? {
        let url = signal.deletingLastPathComponent().appendingPathComponent("summary.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func timestamp(in summary: [String: Any]?) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for key in ["updated_at", "updatedAt", "created_at", "createdAt"] {
            if let value = summary?[key] as? String,
               let date = formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value) {
                return date
            }
            if let value = summary?[key] as? NSNumber {
                let raw = value.doubleValue
                return Date(timeIntervalSince1970: raw > 10_000_000_000 ? raw / 1000 : raw)
            }
        }
        return nil
    }

    private static func integer(_ value: Any?) -> Int? {
        (value as? NSNumber)?.intValue ?? Int(value as? String ?? "")
    }
}
