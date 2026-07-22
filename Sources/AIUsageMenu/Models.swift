import Foundation

struct UsageWindow: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let usedPercent: Double
    let resetsAt: Date?
    let resetDescription: String?

    var remainingPercent: Double {
        min(100, max(0, 100 - usedPercent))
    }
}

struct UsageEntry: Identifiable, Equatable, Sendable {
    let id: String
    let providerID: String
    let providerName: String
    let accountLabel: String?
    let windows: [UsageWindow]
    let error: String?
    let note: String?
    let updatedAt: Date?

    var lowestRemainingPercent: Double? {
        windows.map(\.remainingPercent).min()
    }
}

struct LocalActivityDay: Identifiable, Equatable, Sendable {
    let date: Date
    let tokens: Int
    let estimatedCost: Double

    var id: Date { date }
}

struct ProviderLocalStats: Equatable, Sendable {
    let todayTokens: Int
    let thirtyDayTokens: Int
    let todayCost: Double
    let thirtyDayCost: Double
    let daily: [LocalActivityDay]
    let topModel: String?
    var costAvailable = true
}

enum ProviderFamily: Int, CaseIterable, Hashable, Sendable {
    case claude
    case chatGPT
    case grok
    case openCode

    var displayName: String {
        switch self {
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        case .grok: "Grok"
        case .openCode: "OpenCode"
        }
    }

    var symbol: String {
        switch self {
        case .claude: "sparkles"
        case .chatGPT: "brain.head.profile"
        case .grok: "bolt.fill"
        case .openCode: "chevron.left.forwardslash.chevron.right"
        }
    }

    var installedAppPath: String? {
        switch self {
        case .claude: "/Applications/Claude.app"
        case .chatGPT: "/Applications/ChatGPT.app"
        case .grok: "/Applications/Grok.app"
        case .openCode: "/Applications/OpenCode.app"
        }
    }

    static func family(for providerID: String) -> ProviderFamily? {
        let normalized = providerID.lowercased()
        if normalized.hasPrefix("opencode:") { return .openCode }
        return switch normalized {
        case "claude": .claude
        case "codex", "openai": .chatGPT
        case "grok": .grok
        case "opencode", "opencodego": .openCode
        default: nil
        }
    }
}
