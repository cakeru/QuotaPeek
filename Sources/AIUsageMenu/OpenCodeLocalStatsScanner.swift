import Foundation

enum OpenCodeLocalStatsScanner {
    private struct Row: Decodable {
        let model: String?
        let tokens: String?
        let cost: Double?
        let timeCreated: Double

        enum CodingKeys: String, CodingKey {
            case model, tokens, cost
            case timeCreated = "time_created"
        }
    }
    private struct TokenShape: Decodable {
        let total: Int?
        let input: Int?
        let output: Int?
        let reasoning: Int?
        let cache: Cache?
        struct Cache: Decodable { let write: Int?; let read: Int? }
        var count: Int {
            if let total, total > 0 { return total }
            let generated = (input ?? 0) + (output ?? 0) + (reasoning ?? 0)
            let cached = (cache?.write ?? 0) + (cache?.read ?? 0)
            return generated + cached
        }
    }
    private struct Totals { var tokens = 0; var cost = 0.0 }

    static func fetch(databaseURL: URL, now: Date = Date()) async -> ProviderLocalStats? {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { return nil }
        let start = Calendar.current.date(byAdding: .day, value: -29,
            to: Calendar.current.startOfDay(for: now)) ?? now
        let query = """
        SELECT json_extract(data,'$.modelID') AS model,
               json_extract(data,'$.tokens') AS tokens,
               CAST(json_extract(data,'$.cost') AS REAL) AS cost,
               time_created
        FROM message
        WHERE json_extract(data,'$.role')='assistant' AND time_created >= \(Int(start.timeIntervalSince1970 * 1000));
        """
        guard let data = try? await LocalProcessRunner.run(
            executable: URL(fileURLWithPath: "/usr/bin/sqlite3"), displayName: "OpenCode history",
            arguments: ["-readonly", "-json", databaseURL.path, query]),
              let rows = try? JSONDecoder().decode([Row].self, from: data)
        else { return nil }
        return aggregate(rows: rows, now: now)
    }

    private static func aggregate(rows: [Row], now: Date) -> ProviderLocalStats? {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -29, to: today) else { return nil }
        var daily: [Date: Totals] = [:]
        var modelTokens: [String: Int] = [:]
        for row in rows {
            let tokenData = Data((row.tokens ?? "{}").utf8)
            let tokens = (try? JSONDecoder().decode(TokenShape.self, from: tokenData))?.count ?? 0
            guard tokens > 0 || (row.cost ?? 0) > 0 else { continue }
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: row.timeCreated / 1000))
            guard day >= start else { continue }
            var value = daily[day] ?? Totals()
            value.tokens += tokens
            value.cost += row.cost ?? 0
            daily[day] = value
            modelTokens[row.model ?? "unknown", default: 0] += tokens
        }
        guard !daily.isEmpty else { return nil }
        let days = (0..<30).compactMap { offset -> LocalActivityDay? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let value = daily[date] ?? Totals()
            return LocalActivityDay(date: date, tokens: value.tokens, estimatedCost: value.cost)
        }
        let current = daily[today] ?? Totals()
        return ProviderLocalStats(
            todayTokens: current.tokens, thirtyDayTokens: days.reduce(0) { $0 + $1.tokens },
            todayCost: current.cost, thirtyDayCost: days.reduce(0) { $0 + $1.estimatedCost },
            daily: days, topModel: modelTokens.max(by: { $0.value < $1.value })?.key)
    }
}
