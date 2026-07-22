import Foundation

struct SessionAccessConfiguration: Equatable, Sendable {
    let claude: Bool
    let openAI: Bool
    let grok: Bool

    static let disabled = SessionAccessConfiguration(claude: false, openAI: false, grok: false)
}

struct LocalUsageClient: Sendable {
    func fetchAll(
        sessionAccess: SessionAccessConfiguration = .disabled,
        openCodeProfiles: [OpenCodeProfile] = [],
        enabledProviders: Set<ProviderFamily> = Set(ProviderFamily.allCases)
    ) async throws -> [UsageEntry] {
        await withTaskGroup(of: UsageEntry.self) { group in
            if enabledProviders.contains(.chatGPT) {
                group.addTask { await CodexAdapter.fetch(sessionReaderEnabled: sessionAccess.openAI) }
            }
            if enabledProviders.contains(.claude) {
                group.addTask { await ClaudeAdapter.fetch(sessionReaderEnabled: sessionAccess.claude) }
            }
            if enabledProviders.contains(.openCode) {
                group.addTask { await OpenCodeAdapter.fetch(profile: nil) }
                for profile in openCodeProfiles {
                    group.addTask { await OpenCodeAdapter.fetch(profile: profile) }
                }
            }
            if enabledProviders.contains(.grok) {
                group.addTask { await GrokAdapter.fetch(sessionReaderEnabled: sessionAccess.grok) }
            }

            var result: [UsageEntry] = []
            for await entry in group { result.append(entry) }
            return result.sorted {
                let lhs = ProviderFamily.family(for: $0.providerID)?.rawValue ?? 99
                let rhs = ProviderFamily.family(for: $1.providerID)?.rawValue ?? 99
                return lhs < rhs
            }
        }
    }
}

private enum CodexAdapter {
    static func fetch(sessionReaderEnabled: Bool) async -> UsageEntry {
        do {
            let executable = try LocalProcessRunner.firstExecutable(
                named: "Codex CLI",
                candidates: [
                    "/Applications/ChatGPT.app/Contents/Resources/codex",
                    "/opt/homebrew/bin/codex",
                    "/usr/local/bin/codex",
                ])
            let requests = [
                #"{"method":"initialize","id":1,"params":{"clientInfo":{"name":"quotapeek","title":"QuotaPeek","version":"0.8.0"}}}"#,
                #"{"method":"initialized","params":{}}"#,
                #"{"method":"account/read","id":2,"params":{"refreshToken":false}}"#,
                #"{"method":"account/rateLimits/read","id":3,"params":null}"#,
            ].joined(separator: "\n") + "\n"
            let data = try await LocalProcessRunner.run(
                executable: executable,
                displayName: "Codex CLI",
                arguments: ["-s", "read-only", "-a", "untrusted", "app-server", "--stdio"],
                standardInput: Data(requests.utf8))
            let snapshot = try CodexResponseParser.parse(data)
            return UsageEntry(
                id: "codex:local",
                providerID: "codex",
                providerName: "ChatGPT",
                accountLabel: snapshot.email,
                windows: snapshot.windows,
                error: snapshot.windows.isEmpty ? "Codex returned no rate-limit windows." : nil,
                note: snapshot.plan.map { "\($0.capitalized) plan · read via the official Codex CLI" },
                updatedAt: Date())
        } catch let cliError {
            guard sessionReaderEnabled else {
                return failure(providerID: "codex", name: "ChatGPT", error: cliError)
            }
            do {
                let session = try await OpenAISessionReader.fetch()
                return UsageEntry(
                    id: "codex:local",
                    providerID: "codex",
                    providerName: "ChatGPT",
                    accountLabel: nil,
                    windows: session.windows,
                    error: nil,
                    note: session.plan.map { "\($0.capitalized) plan · \(session.sourceDescription)" }
                        ?? session.sourceDescription,
                    updatedAt: Date())
            } catch {
                return failure(providerID: "codex", name: "ChatGPT", error: error)
            }
        }
    }
}

private enum ClaudeAdapter {
    static func fetch(sessionReaderEnabled: Bool) async -> UsageEntry {
        var identity: ClaudeSnapshot?
        var cliError: Error?
        do {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let executable = try LocalProcessRunner.firstExecutable(
                named: "Claude CLI",
                candidates: [
                    "\(home)/.local/bin/claude",
                    "/opt/homebrew/bin/claude",
                    "/usr/local/bin/claude",
                ])
            let data = try await LocalProcessRunner.run(
                executable: executable,
                displayName: "Claude CLI",
                arguments: ["auth", "status"])
            identity = try ClaudeResponseParser.parse(data)
        } catch {
            cliError = error
        }

        let plan = identity?.plan.map { "\($0.capitalized) plan · " } ?? ""
        guard sessionReaderEnabled else {
            return UsageEntry(
                id: "claude:local",
                providerID: "claude",
                providerName: "Claude",
                accountLabel: identity?.email,
                windows: [],
                error: identity?.loggedIn == false
                    ? "Claude Code is signed out. Enable the optional Claude session reader to use your web session."
                    : cliError?.localizedDescription,
                note: "\(plan)Claude CLI status · enable the session reader for live quota.",
                updatedAt: Date())
        }

        if identity?.loggedIn == true,
           let session = try? await ClaudeSessionReader.fetch()
        {
            return UsageEntry(
                id: "claude:local",
                providerID: "claude",
                providerName: "Claude",
                accountLabel: identity?.email,
                windows: session.windows,
                error: nil,
                note: "\(plan)\(session.sourceDescription)",
                updatedAt: Date())
        }

        do {
            let session = try await ClaudeWebSessionReader.fetch()
            return UsageEntry(
                id: "claude:local",
                providerID: "claude",
                providerName: "Claude",
                accountLabel: session.email ?? identity?.email,
                windows: session.windows,
                error: nil,
                note: "\(plan)\(session.sourceDescription)",
                updatedAt: Date())
        } catch {
            return UsageEntry(
                id: "claude:local",
                providerID: "claude",
                providerName: "Claude",
                accountLabel: identity?.email,
                windows: [],
                error: error.localizedDescription,
                note: "Claude OAuth and web-session quota sources were unavailable.",
                updatedAt: Date())
        }
    }
}

private enum OpenCodeAdapter {
    static func fetch(profile: OpenCodeProfile?) async -> UsageEntry {
        let providerID = profile?.providerID ?? "opencode"
        let database = profile?.databaseURL.path
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/share/opencode/opencode.db").path
        guard FileManager.default.fileExists(atPath: database) else {
            return UsageEntry(
                id: "\(providerID):local",
                providerID: providerID,
                providerName: "OpenCode",
                accountLabel: profile?.label,
                windows: [],
                error: profile == nil
                    ? "OpenCode local database was not found."
                    : "Launch OpenCode with this account to begin tracking usage.",
                note: profile == nil ? nil : "Managed isolated OpenCode account.",
                updatedAt: Date())
        }
        do {
            let now = Int64(Date().timeIntervalSince1970 * 1_000)
            let fiveHours = now - 5 * 60 * 60 * 1_000
            let week = now - 7 * 24 * 60 * 60 * 1_000
            let month = now - 30 * 24 * 60 * 60 * 1_000
            let query = """
                SELECT
                  COALESCE(SUM(CASE WHEN time_created >= \(fiveHours) THEN CAST(json_extract(data, '$.cost') AS REAL) ELSE 0 END), 0) AS five_hours,
                  COALESCE(SUM(CASE WHEN time_created >= \(week) THEN CAST(json_extract(data, '$.cost') AS REAL) ELSE 0 END), 0) AS weekly,
                  COALESCE(SUM(CASE WHEN time_created >= \(month) THEN CAST(json_extract(data, '$.cost') AS REAL) ELSE 0 END), 0) AS monthly
                FROM message
                WHERE json_extract(data, '$.role') = 'assistant'
                  AND json_extract(data, '$.providerID') = 'opencode-go';
                """
            let data = try await LocalProcessRunner.run(
                executable: URL(fileURLWithPath: "/usr/bin/sqlite3"),
                displayName: "OpenCode database reader",
                arguments: ["-readonly", "-json", database, query])
            let costs = try OpenCodeResponseParser.parse(data)
            let limits: [(String, String, Double, Double)] = [
                ("five-hours", "5-hour estimate", costs.fiveHours, 12),
                ("weekly", "Weekly estimate", costs.weekly, 30),
                ("monthly", "Monthly estimate", costs.monthly, 60),
            ]
            let windows = limits.map { id, label, cost, limit in
                UsageWindow(
                    id: "\(providerID)-\(id)",
                    label: label,
                    usedPercent: cost / limit * 100,
                    resetsAt: nil,
                    resetDescription: String(format: "$%.2f local / $%.0f", cost, limit))
            }
            return UsageEntry(
                id: "\(providerID):local",
                providerID: providerID,
                providerName: "OpenCode",
                accountLabel: profile?.label,
                windows: windows,
                error: nil,
                note: profile == nil
                    ? "Local database estimate; usage on other devices is not included."
                    : "Isolated local estimate for this account; other devices are not included.",
                updatedAt: Date())
        } catch {
            return UsageEntry(
                id: "\(providerID):local",
                providerID: providerID,
                providerName: "OpenCode",
                accountLabel: profile?.label,
                windows: [],
                error: error.localizedDescription,
                note: nil,
                updatedAt: Date())
        }
    }
}

private enum GrokAdapter {
    static func fetch(sessionReaderEnabled: Bool) async -> UsageEntry {
        if sessionReaderEnabled {
            do {
                let session = try await GrokSessionReader.fetch()
                return UsageEntry(
                    id: "grok:local",
                    providerID: "grok",
                    providerName: "Grok",
                    accountLabel: nil,
                    windows: session.windows,
                    error: nil,
                    note: session.sourceDescription,
                    updatedAt: Date())
            } catch {
                return failure(providerID: "grok", name: "Grok", error: error)
            }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.local/bin/grok",
            "/opt/homebrew/bin/grok",
            "/usr/local/bin/grok",
        ]
        let installed = candidates.contains(where: FileManager.default.isExecutableFile(atPath:))
        return UsageEntry(
            id: "grok:local",
            providerID: "grok",
            providerName: "Grok",
            accountLabel: nil,
            windows: [],
            error: installed
                ? "This Grok CLI does not expose a trusted local quota command."
                : "Enable Grok session access to read your grok.com Chrome session.",
            note: "Session access is disabled by default.",
            updatedAt: Date())
    }
}

private func failure(providerID: String, name: String, error: Error) -> UsageEntry {
    UsageEntry(
        id: "\(providerID):local",
        providerID: providerID,
        providerName: name,
        accountLabel: nil,
        windows: [],
        error: error.localizedDescription,
        note: nil,
        updatedAt: Date())
}
