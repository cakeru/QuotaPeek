import Foundation

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var entries: [UsageEntry] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isClaudeSessionReaderEnabled: Bool
    @Published private(set) var isOpenAISessionReaderEnabled: Bool
    @Published private(set) var isGrokSessionReaderEnabled: Bool
    @Published private(set) var openCodeProfiles: [OpenCodeProfile]
    @Published private(set) var localStats: [String: ProviderLocalStats] = [:]
    @Published private(set) var enabledProviderFamilies: Set<ProviderFamily>

    private let client = LocalUsageClient()
    private var refreshLoop: Task<Void, Never>?
    private var providerOrder: [String]

    init() {
        let defaults = UserDefaults.standard
        openCodeProfiles = OpenCodeProfileManager.loadProfiles()
        providerOrder = defaults.stringArray(forKey: "providerOrder")
            ?? ["claude", "codex", "grok", "opencode"]
        enabledProviderFamilies = Self.initialEnabledProviderFamilies(defaults: defaults)
        isClaudeSessionReaderEnabled = UserDefaults.standard.bool(
            forKey: "enableClaudeSessionReader")
        isOpenAISessionReaderEnabled = UserDefaults.standard.bool(
            forKey: "enableOpenAISessionReader")
        isGrokSessionReaderEnabled = UserDefaults.standard.bool(
            forKey: "enableGrokSessionReader")
    }

    var menuBarText: String {
        Self.menuBarText(for: entries)
    }

    static func menuBarText(for entries: [UsageEntry]) -> String {
        let remaining = entries.first?.lowestRemainingPercent
        guard let remaining else { return "--" }
        return "\(Int(remaining.rounded()))%"
    }

    func start() {
        guard refreshLoop == nil else { return }
        refreshLoop = Task { [weak self] in
            guard let self else { return }
            await self.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                guard !Task.isCancelled else { break }
                await self.refresh()
            }
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let profiles = openCodeProfiles
            let enabled = enabledProviderFamilies
            let home = FileManager.default.homeDirectoryForCurrentUser
            let defaultOpenCodeDatabase = home.appendingPathComponent(
                ".local/share/opencode/opencode.db")
            let codexStatsTask = enabled.contains(.chatGPT)
                ? Task { await CodexLocalStatsScanner.fetch() } : nil
            let claudeStatsTask = enabled.contains(.claude)
                ? Task { await ClaudeLocalStatsScanner.fetch() } : nil
            let openCodeStatsTask = enabled.contains(.openCode)
                ? Task { await OpenCodeLocalStatsScanner.fetch(databaseURL: defaultOpenCodeDatabase) }
                : nil
            let grokStatsTask = enabled.contains(.grok)
                ? Task { await GrokLocalStatsScanner.fetch() } : nil
            let latest = try await client.fetchAll(sessionAccess: SessionAccessConfiguration(
                claude: isClaudeSessionReaderEnabled,
                openAI: isOpenAISessionReaderEnabled,
                grok: isGrokSessionReaderEnabled),
                openCodeProfiles: profiles,
                enabledProviders: enabled)
            let now = Date()
            var refreshedStats: [String: ProviderLocalStats] = [:]
            if let stats = await codexStatsTask?.value { refreshedStats["codex"] = stats }
            if let stats = await claudeStatsTask?.value { refreshedStats["claude"] = stats }
            if let stats = await openCodeStatsTask?.value { refreshedStats["opencode"] = stats }
            if let stats = await grokStatsTask?.value { refreshedStats["grok"] = stats }
            if enabled.contains(.openCode) {
                await withTaskGroup(of: (String, ProviderLocalStats?).self) { group in
                    for profile in profiles {
                    group.addTask {
                        (profile.providerID, await OpenCodeLocalStatsScanner.fetch(
                            databaseURL: profile.databaseURL))
                    }
                    }
                    for await (providerID, stats) in group {
                        if let stats { refreshedStats[providerID] = stats }
                    }
                }
            }
            guard enabled == enabledProviderFamilies else { return }
            localStats = refreshedStats
            entries = sortedByProviderOrder(latest)
            lastUpdated = now
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var enabledSessionReaderCount: Int {
        [isClaudeSessionReaderEnabled, isOpenAISessionReaderEnabled, isGrokSessionReaderEnabled]
            .filter { $0 }.count
    }

    func stats(for providerID: String) -> ProviderLocalStats? {
        localStats[providerID]
    }

    func isSessionReaderEnabled(for family: ProviderFamily) -> Bool {
        switch family {
        case .claude: isClaudeSessionReaderEnabled
        case .chatGPT: isOpenAISessionReaderEnabled
        case .grok: isGrokSessionReaderEnabled
        case .openCode: false
        }
    }

    func isProviderEnabled(_ family: ProviderFamily) -> Bool {
        enabledProviderFamilies.contains(family)
    }

    func setProviderEnabled(_ enabled: Bool, for family: ProviderFamily) {
        if enabled {
            enabledProviderFamilies.insert(family)
        } else {
            enabledProviderFamilies.remove(family)
            entries.removeAll { ProviderFamily.family(for: $0.providerID) == family }
            localStats = localStats.filter {
                ProviderFamily.family(for: $0.key) != family
            }
        }
        UserDefaults.standard.set(
            enabledProviderFamilies.map(\.rawValue).sorted(),
            forKey: "enabledProviderFamilies")
        requestRefresh()
    }

    func setSessionReaderEnabled(_ enabled: Bool, for family: ProviderFamily) {
        switch family {
        case .claude:
            isClaudeSessionReaderEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: "enableClaudeSessionReader")
        case .chatGPT:
            isOpenAISessionReaderEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: "enableOpenAISessionReader")
        case .grok:
            isGrokSessionReaderEnabled = enabled
            UserDefaults.standard.set(enabled, forKey: "enableGrokSessionReader")
        case .openCode:
            return
        }
        requestRefresh()
    }

    func moveProvider(_ providerID: String, relativeTo targetID: String) {
        guard providerID != targetID else { return }
        let visibleIDs = entries.map(\.providerID)
        for id in visibleIDs where !providerOrder.contains(id) {
            providerOrder.append(id)
        }
        providerOrder = Self.reorderedProviderIDs(
            providerOrder, moving: providerID, relativeTo: targetID)
        UserDefaults.standard.set(providerOrder, forKey: "providerOrder")
        entries = sortedByProviderOrder(entries)
    }

    func moveProvider(_ providerID: String, by offset: Int) {
        let visibleIDs = entries.map(\.providerID)
        guard let index = visibleIDs.firstIndex(of: providerID) else { return }
        let targetIndex = index + offset
        guard visibleIDs.indices.contains(targetIndex) else { return }
        moveProvider(providerID, relativeTo: visibleIDs[targetIndex])
    }

    func addOpenCodeProfile(label: String, apiKey: String) throws {
        let profile = try OpenCodeProfileManager.createProfile(label: label, apiKey: apiKey)
        openCodeProfiles.append(profile)
        if !providerOrder.contains(profile.providerID) {
            providerOrder.append(profile.providerID)
            UserDefaults.standard.set(providerOrder, forKey: "providerOrder")
        }
        Task { await refresh() }
    }

    func isManagedOpenCodeProvider(_ providerID: String) -> Bool {
        openCodeProfiles.contains { $0.providerID == providerID }
    }

    func launchManagedOpenCode(providerID: String) throws {
        guard let profile = openCodeProfiles.first(where: { $0.providerID == providerID }) else {
            return
        }
        try OpenCodeProfileManager.launch(profile)
    }

    func removeManagedOpenCode(providerID: String) throws {
        guard let profile = openCodeProfiles.first(where: { $0.providerID == providerID }) else {
            return
        }
        try OpenCodeProfileManager.remove(profile)
        openCodeProfiles.removeAll { $0.id == profile.id }
        providerOrder.removeAll { $0 == providerID }
        UserDefaults.standard.set(providerOrder, forKey: "providerOrder")
        entries.removeAll { $0.providerID == providerID }
    }

    static func reorderedProviderIDs(
        _ order: [String],
        moving providerID: String,
        relativeTo targetID: String
    ) -> [String] {
        guard providerID != targetID,
              let sourceIndex = order.firstIndex(of: providerID),
              let targetIndex = order.firstIndex(of: targetID)
        else { return order }
        var result = order
        result.remove(at: sourceIndex)
        if sourceIndex < targetIndex {
            result.insert(providerID, at: min(targetIndex, result.count))
        } else {
            result.insert(providerID, at: result.firstIndex(of: targetID) ?? 0)
        }
        return result
    }

    static func initialEnabledProviderFamilies(defaults: UserDefaults) -> Set<ProviderFamily> {
        if let rawValues = defaults.array(forKey: "enabledProviderFamilies") as? [Int] {
            return Set(rawValues.compactMap(ProviderFamily.init(rawValue:)))
        }
        if defaults.object(forKey: "providerOrder") != nil {
            // Preserve the visible cards for upgrades from versions before provider selection.
            return Set(ProviderFamily.allCases)
        }
        return [.claude]
    }


    private func sortedByProviderOrder(_ values: [UsageEntry]) -> [UsageEntry] {
        values.sorted {
            let lhs = providerOrder.firstIndex(of: $0.providerID) ?? Int.max
            let rhs = providerOrder.firstIndex(of: $1.providerID) ?? Int.max
            if lhs != rhs { return lhs < rhs }
            return $0.providerID < $1.providerID
        }
    }

    private func requestRefresh() {
        Task { [weak self] in
            guard let self else { return }
            while self.isRefreshing {
                try? await Task.sleep(for: .milliseconds(100))
            }
            await self.refresh()
        }
    }

    deinit {
        refreshLoop?.cancel()
    }
}
