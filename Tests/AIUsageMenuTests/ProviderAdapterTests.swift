import Foundation
import Testing
@testable import AIUsageMenu

struct ProviderAdapterTests {
    @Test
    func localClientAlwaysReturnsOneCardPerProvider() async throws {
        let entries = try await LocalUsageClient().fetchAll()

        #expect(entries.count == 4)
        #expect(Set(entries.map(\.providerID)) == ["claude", "codex", "grok", "opencode"])
    }

    @Test
    func localClientAddsOneCardPerManagedOpenCodeAccount() async throws {
        let profile = OpenCodeProfile(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            label: "Work")

        let entries = try await LocalUsageClient().fetchAll(openCodeProfiles: [profile])
        let managed = try #require(entries.first { $0.providerID == profile.providerID })

        #expect(entries.count == 5)
        #expect(managed.accountLabel == "Work")
        #expect(ProviderFamily.family(for: managed.providerID) == .openCode)
    }

    @Test
    func localClientOnlyProbesEnabledPlatforms() async throws {
        let entries = try await LocalUsageClient().fetchAll(enabledProviders: [.openCode])

        #expect(entries.count == 1)
        #expect(entries.first?.providerID == "opencode")
    }

    @Test @MainActor
    func freshInstallEnablesOnlyClaude() throws {
        let suite = "QuotaPeekTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(UsageStore.initialEnabledProviderFamilies(defaults: defaults) == [.claude])

        defaults.set([ProviderFamily.grok.rawValue], forKey: "enabledProviderFamilies")
        #expect(UsageStore.initialEnabledProviderFamilies(defaults: defaults) == [.grok])
    }

    @Test
    func liveClaudeSessionReaderWhenExplicitlyRequested() async throws {
        guard ProcessInfo.processInfo.environment["AI_USAGE_TEST_SESSION"] == "1" else { return }

        let entries = try await LocalUsageClient().fetchAll(sessionAccess: SessionAccessConfiguration(
            claude: true, openAI: false, grok: false))
        let claude = try #require(entries.first { $0.providerID == "claude" })

        #expect(!claude.windows.isEmpty)
        #expect(claude.error == nil)
    }

    @Test
    func liveOpenAISessionReaderWhenExplicitlyRequested() async throws {
        guard ProcessInfo.processInfo.environment["AI_USAGE_TEST_OPENAI_SESSION"] == "1" else { return }

        let snapshot = try await OpenAISessionReader.fetch()

        #expect(!snapshot.windows.isEmpty)
    }

    @Test
    func parsesCodexAccountAndRateLimits() throws {
        let jsonLines = """
        {"id":1,"result":{"userAgent":"test"}}
        {"id":2,"result":{"account":{"type":"chatgpt","email":"person@example.com","planType":"pro"},"requiresOpenaiAuth":true}}
        {"id":3,"result":{"rateLimits":{"primary":{"usedPercent":21,"windowDurationMins":300,"resetsAt":1784635200},"secondary":{"usedPercent":40.5,"windowDurationMins":10080,"resetsAt":1785067200},"planType":"pro"}}}
        """

        let snapshot = try CodexResponseParser.parse(Data(jsonLines.utf8))

        #expect(snapshot.email == "person@example.com")
        #expect(snapshot.plan == "pro")
        #expect(snapshot.windows.map(\.label) == ["Session", "Weekly"])
        #expect(snapshot.windows[1].remainingPercent == 59.5)
    }

    @Test
    func parsesClaudeIdentityWithoutRequiringAnEmail() throws {
        let data = Data(#"{"loggedIn":true,"subscriptionType":"pro","apiProvider":"firstParty"}"#.utf8)
        let snapshot = try ClaudeResponseParser.parse(data)

        #expect(snapshot.loggedIn)
        #expect(snapshot.email == nil)
        #expect(snapshot.plan == "pro")
    }

    @Test
    func parsesClaudeSessionUsageWindows() throws {
        let data = Data(#"{"five_hour":{"utilization":31.5,"resets_at":"2026-07-21T12:00:00Z"},"seven_day":{"utilization":62,"resets_at":"2026-07-26T12:00:00Z"},"seven_day_opus":null}"#.utf8)

        let windows = try ClaudeSessionReader.parseUsage(data)

        #expect(windows.map(\.label) == ["Session", "Weekly"])
        #expect(windows[0].remainingPercent == 68.5)
        #expect(windows[1].resetsAt != nil)
    }

    @Test
    func parsesClaudeWebOrganizationAndHonorsActiveOrganization() throws {
        let data = Data(#"[{"uuid":"org-one"},{"uuid":"org-two"}]"#.utf8)

        #expect(try ClaudeWebSessionReader.parseOrganizationID(data, preferredID: "org-two") == "org-two")
        #expect(try ClaudeWebSessionReader.parseOrganizationID(data, preferredID: "missing") == "org-one")
    }

    @Test
    func parsesOpenAIUsageWindows() throws {
        let data = Data(#"{"plan_type":"pro","rate_limit":{"primary_window":{"used_percent":24.5,"reset_at":1784635200},"secondary_window":{"used_percent":61,"reset_at":1785067200}}}"#.utf8)

        let snapshot = try OpenAISessionReader.parseUsage(data)

        #expect(snapshot.plan == "pro")
        #expect(snapshot.windows.map(\.label) == ["Session", "Weekly"])
        #expect(snapshot.windows[0].remainingPercent == 75.5)
        #expect(snapshot.windows[1].resetsAt != nil)
    }

    @Test
    func parsesGrokFastAllowance() throws {
        let data = Data(#"{"windowSizeSeconds":7200,"remainingQueries":17,"waitTimeSeconds":900,"totalQueries":25}"#.utf8)
        let now = Date(timeIntervalSince1970: 1_784_635_200)

        let windows = try GrokSessionReader.parseUsage(data, now: now)

        #expect(windows.count == 1)
        #expect(windows[0].usedPercent == 32)
        #expect(windows[0].resetDescription == "17 of 25 left · 2h window")
        #expect(windows[0].resetsAt == now.addingTimeInterval(900))
    }

    @Test
    func parsesOpenCodeLocalCosts() throws {
        let data = Data(#"[{"five_hours":1.25,"weekly":10,"monthly":16.5}]"#.utf8)
        let costs = try OpenCodeResponseParser.parse(data)

        #expect(costs.fiveHours == 1.25)
        #expect(costs.weekly == 10)
        #expect(costs.monthly == 16.5)
    }

    @Test
    func processEnvironmentDropsCredentialsAndInjectionVariables() {
        let source = [
            "HOME": "/Users/test",
            "USER": "test",
            "OPENAI_API_KEY": "secret",
            "ANTHROPIC_API_KEY": "secret",
            "DYLD_INSERT_LIBRARIES": "/tmp/unsafe.dylib",
            "PATH": "/tmp/unsafe",
        ]

        let environment = LocalProcessRunner.sanitizedEnvironment(source: source)

        #expect(environment["HOME"] == "/Users/test")
        #expect(environment["OPENAI_API_KEY"] == nil)
        #expect(environment["ANTHROPIC_API_KEY"] == nil)
        #expect(environment["DYLD_INSERT_LIBRARIES"] == nil)
        #expect(environment["PATH"]?.contains("/tmp/unsafe") == false)
    }

    @Test @MainActor
    func reordersProviderCardsInBothDirections() {
        let order = ["claude", "codex", "grok", "opencode"]

        #expect(UsageStore.reorderedProviderIDs(
            order, moving: "opencode", relativeTo: "claude")
            == ["opencode", "claude", "codex", "grok"])
        #expect(UsageStore.reorderedProviderIDs(
            order, moving: "claude", relativeTo: "opencode")
            == ["codex", "grok", "opencode", "claude"])
    }

    @Test @MainActor
    func menuBarMeterUsesOnlyTheTopProvider() {
        let top = UsageEntry(
            id: "top", providerID: "claude", providerName: "Claude", accountLabel: nil,
            windows: [UsageWindow(
                id: "top-window", label: "Weekly", usedPercent: 20,
                resetsAt: nil, resetDescription: nil)],
            error: nil, note: nil, updatedAt: nil)
        let lower = UsageEntry(
            id: "lower", providerID: "codex", providerName: "ChatGPT", accountLabel: nil,
            windows: [UsageWindow(
                id: "lower-window", label: "Weekly", usedPercent: 95,
                resetsAt: nil, resetDescription: nil)],
            error: nil, note: nil, updatedAt: nil)

        #expect(UsageStore.menuBarText(for: [top, lower]) == "80%")
        #expect(UsageStore.menuBarText(for: [lower, top]) == "5%")
        #expect(UsageStore.menuBarText(for: []) == "--")
    }

    @Test
    func scansCodexTokenHistoryWithoutReadingConversationContent() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapeek-stats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = """
        {"timestamp":"2026-07-22T10:00:00.000Z","type":"turn_context","payload":{"model":"gpt-5.6-sol","user_message":"must not be parsed"}}
        {"timestamp":"2026-07-22T10:01:00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":1000,"cached_input_tokens":800,"output_tokens":100}}}}
        """
        try log.write(to: root.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)
        let now = try #require(ISO8601DateFormatter().date(from: "2026-07-22T12:00:00Z"))
        let stats = try #require(CodexLocalStatsScanner.scan(now: now, roots: [root]))

        #expect(stats.todayTokens == 1100)
        #expect(stats.thirtyDayTokens == 1100)
        #expect(abs(stats.todayCost - 0.0044) < 0.000_001)
        #expect(stats.topModel == "gpt-5.6-sol")
    }

    @Test
    func scansClaudeUsageAndDeduplicatesRepeatedMessageIDs() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapeek-claude-stats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let row = #"{"timestamp":"2026-07-22T10:00:00.000Z","type":"assistant","message":{"id":"msg-one","model":"claude-sonnet-5","usage":{"input_tokens":1000,"cache_creation_input_tokens":2000,"cache_read_input_tokens":3000,"output_tokens":400,"cache_creation":{"ephemeral_1h_input_tokens":2000}},"content":"must not be parsed"}}"#
        try "\(row)\n\(row)".write(
            to: root.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)
        let now = try #require(ISO8601DateFormatter().date(from: "2026-07-22T12:00:00Z"))
        let stats = try #require(ClaudeLocalStatsScanner.scan(now: now, roots: [root]))

        #expect(stats.todayTokens == 6400)
        #expect(stats.thirtyDayTokens == 6400)
        #expect(abs(stats.todayCost - 0.0146) < 0.000_001)
        #expect(stats.topModel == "claude-sonnet-5")
    }

    @Test
    func scansGrokContextSignalsWithoutReadingConversationStreams() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("quotapeek-grok-stats-\(UUID().uuidString)", isDirectory: true)
        let session = base.appendingPathComponent("project/session", isDirectory: true)
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try #"{"contextTokensUsed":12345,"modelsUsed":["grok-code-fast"]}"#.write(
            to: session.appendingPathComponent("signals.json"), atomically: true, encoding: .utf8)
        try #"{"updatedAt":"2026-07-22T10:00:00.000Z","current_model_id":"grok-code-fast","title":"must not be parsed"}"#.write(
            to: session.appendingPathComponent("summary.json"), atomically: true, encoding: .utf8)
        let now = try #require(ISO8601DateFormatter().date(from: "2026-07-22T12:00:00Z"))
        let stats = try #require(GrokLocalStatsScanner.scan(now: now, root: base))

        #expect(stats.todayTokens == 12345)
        #expect(stats.topModel == "grok-code-fast")
        #expect(!stats.costAvailable)
    }

    @Test
    func createsMinimalOpenCodeAuthDocumentWithoutMetadata() throws {
        let data = try OpenCodeProfileManager.authFileData(apiKey: "private-test-key")
        let object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: [String: String]])

        #expect(object == ["opencode-go": ["type": "api", "key": "private-test-key"]])
    }

    @Test
    func safelyQuotesManagedLauncherPaths() {
        #expect(OpenCodeProfileManager.shellQuoted("/Users/Jane Doe/work") == "'/Users/Jane Doe/work'")
        #expect(OpenCodeProfileManager.shellQuoted("/Users/O'Brien") == "'/Users/O'\\''Brien'")
    }

    @Test
    func notchPanelStaysCenteredAndTopAligned() {
        let screen = CGRect(x: 0, y: 0, width: 1_512, height: 982)
        let compact = NotchLayout.panelFrame(
            screenFrame: screen, topInset: 38, compactWidth: 190, expanded: false)
        let expanded = NotchLayout.panelFrame(
            screenFrame: screen, topInset: 38, compactWidth: 190, expanded: true)

        #expect(compact.midX == screen.midX)
        #expect(compact.maxY == screen.maxY)
        #expect(compact.height == 66)
        #expect(expanded.midX == screen.midX)
        #expect(expanded.maxY == screen.maxY)
        #expect(expanded.width == 304)
        #expect(expanded.height == 720)
        #expect(UsagePanelMetrics.width == 288)
        #expect(UsagePanelMetrics.height == 660)
    }

    @Test
    func memorySecretCacheLoadsOnlyOnce() async throws {
        let counter = SecretLoadCounter()
        let cache = MemorySecretCache { counter.load() }

        #expect(try await cache.value() == Data("secret".utf8))
        #expect(try await cache.value() == Data("secret".utf8))
        #expect(counter.loads == 1)
    }
}

private final class SecretLoadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var loads: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func load() -> Data {
        lock.lock()
        value += 1
        lock.unlock()
        return Data("secret".utf8)
    }
}
