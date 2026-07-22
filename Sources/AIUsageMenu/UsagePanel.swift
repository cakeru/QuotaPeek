import AppKit
import SwiftUI

enum UsagePanelMetrics {
    static let width: CGFloat = 288
    static let height: CGFloat = 660
    static let contentHeight: CGFloat = 548
}

struct UsagePanel: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var notchModel: NotchPanelModel
    @State private var openCodeActionError: String?

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            Group {
                if store.entries.isEmpty, store.isRefreshing {
                    loadingView
                } else if store.entries.isEmpty {
                    emptyView
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(Array(store.entries.enumerated()), id: \.element.id) { index, entry in
                                ProviderCard(
                                    entry: entry,
                                    localStats: store.stats(for: entry.providerID),
                                    canMoveUp: index > 0,
                                    canMoveDown: index < store.entries.count - 1,
                                    onMoveUp: { store.moveProvider(entry.providerID, by: -1) },
                                    onMoveDown: { store.moveProvider(entry.providerID, by: 1) },
                                    onLaunch: store.isManagedOpenCodeProvider(entry.providerID) ? {
                                        do {
                                            try store.launchManagedOpenCode(providerID: entry.providerID)
                                        } catch {
                                            openCodeActionError = error.localizedDescription
                                        }
                                    } : nil,
                                    onRemove: store.isManagedOpenCodeProvider(entry.providerID) ? {
                                        do {
                                            try store.removeManagedOpenCode(providerID: entry.providerID)
                                        } catch {
                                            openCodeActionError = error.localizedDescription
                                        }
                                    } : nil)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                    }
                }
            }
            .frame(height: UsagePanelMetrics.contentHeight)

            Divider()
            footer
        }
        .frame(width: UsagePanelMetrics.width, height: UsagePanelMetrics.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .task { store.start() }
        .alert(
            "OpenCode",
            isPresented: Binding(
                get: { openCodeActionError != nil },
                set: { if !$0 { openCodeActionError = nil } })
        ) {
            Button("OK") { openCodeActionError = nil }
        } message: {
            Text(openCodeActionError ?? "Unknown error")
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("QuotaPeek")
                    .font(.headline)
                Text(updatedText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if store.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            }

            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .disabled(store.isRefreshing)
            .help("Refresh")
        }
        .padding(.horizontal, 12)
        .frame(height: 62)
    }

    private var footer: some View {
        HStack(spacing: 13) {
            Button {
                SettingsWindowController.shared.show(store: store, notchModel: notchModel)
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Open QuotaPeek Settings")

            Spacer()
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .frame(height: 48)
    }

    private var loadingView: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("Reading usage…")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
    }

    private var emptyView: some View {
        VStack(spacing: 8) {
            Image(systemName: "gauge.with.dots.needle.0percent")
                .font(.title)
                .foregroundStyle(.secondary)
            Text(store.enabledProviderFamilies.isEmpty
                 ? "No platforms enabled. Open Settings below to choose what QuotaPeek displays."
                 : store.errorMessage ?? "No local provider data is available yet.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 150)
    }

    private var updatedText: String {
        guard let lastUpdated = store.lastUpdated else { return "Waiting for first refresh" }
        return "Updated \(lastUpdated.formatted(.relative(presentation: .named)))"
    }

}

private struct ProviderCard: View {
    let entry: UsageEntry
    let localStats: ProviderLocalStats?
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onLaunch: (() -> Void)?
    let onRemove: (() -> Void)?
    @State private var showingRemoveConfirmation = false
    @State private var isShowingStats = false
    @AppStorage private var customAccountLabel: String

    init(
        entry: UsageEntry,
        localStats: ProviderLocalStats?,
        canMoveUp: Bool,
        canMoveDown: Bool,
        onMoveUp: @escaping () -> Void,
        onMoveDown: @escaping () -> Void,
        onLaunch: (() -> Void)?,
        onRemove: (() -> Void)?
    ) {
        self.entry = entry
        self.localStats = localStats
        self.canMoveUp = canMoveUp
        self.canMoveDown = canMoveDown
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.onLaunch = onLaunch
        self.onRemove = onRemove
        self._customAccountLabel = AppStorage(
            wrappedValue: "",
            "customAccountLabel.\(entry.id)")
    }

    var family: ProviderFamily? {
        ProviderFamily.family(for: entry.providerID)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isShowingStats {
                statsFace
                    .transition(.opacity)
            } else {
                frontFace
                    .transition(.opacity)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06)))
        .animation(.easeOut(duration: 0.16), value: isShowingStats)
        .confirmationDialog(
            "Remove \(entry.accountLabel ?? "OpenCode account")?",
            isPresented: $showingRemoveConfirmation
        ) {
            Button("Remove Account", role: .destructive) { onRemove?() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes its managed OpenCode credential, local sessions, and usage database.")
        }
    }

    private var frontFace: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ProviderLogo(family: family)
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.providerName)
                        .font(.subheadline.weight(.semibold))
                    if let account = entry.accountLabel {
                        Text(account)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if family == .openCode {
                        TextField("Add email or label", text: $customAccountLabel)
                            .textFieldStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: 125)
                    }
                }

                Spacer()

                if let remaining = entry.lowestRemainingPercent {
                    Text("\(Int(remaining.rounded()))% left")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(color(for: remaining))
                }

                flipButton(showStats: true)

                VStack(spacing: 1) {
                    Button(action: onMoveUp) {
                        Image(systemName: "chevron.up")
                            .frame(width: 14, height: 10)
                    }
                    .disabled(!canMoveUp)
                    .help("Move \(entry.providerName) up")

                    Button(action: onMoveDown) {
                        Image(systemName: "chevron.down")
                            .frame(width: 14, height: 10)
                    }
                    .disabled(!canMoveDown)
                    .help("Move \(entry.providerName) down")
                }
                .buttonStyle(.plain)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            }

            if let error = entry.error, entry.windows.isEmpty {
                Text(shortError(error))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                ForEach(entry.windows) { window in
                    WindowRow(window: window, family: family)
                }
            }

            if let note = entry.note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if onLaunch != nil || onRemove != nil {
                HStack {
                    if let onLaunch {
                        Button(action: onLaunch) {
                            Label("Launch this account", systemImage: "terminal")
                        }
                        .buttonStyle(.borderless)
                    }

                    Spacer()

                    if onRemove != nil {
                        Button(role: .destructive) {
                            showingRemoveConfirmation = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this managed account")
                    }
                }
                .font(.caption.weight(.medium))
            }
        }
    }

    private var statsFace: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ProviderLogo(family: family)
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(entry.providerName) Stats")
                        .font(.subheadline.weight(.semibold))
                    Text(entry.accountLabel ?? "Current account")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()
                flipButton(showStats: false)
            }

            if let stats = localStats {
                HStack {
                    activityMetric(
                        label: stats.costAvailable ? "Today" : "Today cost",
                        value: stats.costAvailable ? currency(stats.todayCost) : "—")
                    Spacer()
                    activityMetric(
                        label: stats.costAvailable ? "30d" : "30d cost",
                        value: stats.costAvailable ? currency(stats.thirtyDayCost) : "—")
                }

                HStack {
                    activityMetric(label: "Today tokens", value: compactNumber(stats.todayTokens))
                    Spacer()
                    activityMetric(label: "30d tokens", value: compactNumber(stats.thirtyDayTokens))
                }

                LocalActivityColumns(
                    days: Array(stats.daily.suffix(14)),
                    tint: providerColor(for: family))

                if let topModel = stats.topModel {
                    Text("Top model: \(topModel)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(stats.costAvailable
                     ? "Estimated from token usage · not a subscription bill"
                     : "Local context-token activity · billing cost unavailable")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else if entry.windows.isEmpty {
                Text(shortError(entry.error ?? "No local activity statistics are available yet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else {
                Text("No local activity history was found for this provider.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let note = entry.note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
    }

    private func flipButton(showStats: Bool) -> some View {
        Button {
            isShowingStats = showStats
        } label: {
            Image(systemName: showStats ? "chart.bar.xaxis" : "gauge.with.dots.needle.67percent")
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(showStats ? "Show usage statistics" : "Show quota meters")
        .accessibilityLabel(showStats ? "Show usage statistics" : "Show quota meters")
    }

    private func activityMetric(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .frame(width: 92, alignment: .leading)
    }

    private func currency(_ value: Double) -> String {
        String(format: "$%.2f", value)
    }

    private func compactNumber(_ value: Int) -> String {
        switch value {
        case 1_000_000...:
            return String(format: value >= 10_000_000 ? "%.0fM" : "%.1fM", Double(value) / 1_000_000)
        case 1_000...:
            return String(format: value >= 10_000 ? "%.0fK" : "%.1fK", Double(value) / 1_000)
        default:
            return "\(value)"
        }
    }

    private func shortError(_ value: String) -> String {
        if value.localizedCaseInsensitiveContains("hostname") {
            return "Could not reach the provider. Try refreshing."
        }
        if value.count > 130 {
            return String(value.prefix(127)) + "…"
        }
        return value
    }

}

private struct LocalActivityColumns: View {
    let days: [LocalActivityDay]
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomTrailing) {
                VStack(spacing: 0) {
                    Divider().opacity(0.35)
                    Spacer()
                    Divider().opacity(0.25)
                    Spacer()
                    Divider().opacity(0.2)
                }

                HStack(alignment: .bottom, spacing: 3) {
                    Spacer(minLength: 0)
                    ForEach(days) { day in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(tint.opacity(0.82))
                            .frame(height: barHeight(
                                day.estimatedCost,
                                available: geometry.size.height))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(height: 54)
        .accessibilityLabel("Estimated daily cost over time")
        .accessibilityValue("\(days.count) days")
    }

    private func barHeight(_ value: Double, available: CGFloat) -> CGFloat {
        let maximum = days.map(\.estimatedCost).max() ?? 0
        guard maximum > 0, value > 0 else { return 1 }
        return max(2, available * value / maximum)
    }
}

struct ProviderLogo: View {
    let family: ProviderFamily?

    var body: some View {
        Group {
            if let image = providerImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: family?.symbol ?? "circle.grid.2x2.fill")
                    .resizable()
                    .scaledToFit()
            }
        }
        .foregroundStyle(.primary)
        .accessibilityHidden(true)
    }

    private var providerImage: NSImage? {
        guard let path = family?.installedAppPath,
              FileManager.default.fileExists(atPath: path)
        else { return nil }
        return NSWorkspace.shared.icon(forFile: path)
    }
}

private struct WindowRow: View {
    let window: UsageWindow
    let family: ProviderFamily?

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(window.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(resetText)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            ProviderUsageBar(
                value: window.remainingPercent,
                tint: providerColor(for: family))
        }
    }

    private var resetText: String {
        if let resetsAt = window.resetsAt {
            return "resets \(resetsAt.formatted(.relative(presentation: .numeric)))"
        }
        return window.resetDescription ?? "\(Int(window.remainingPercent.rounded()))% left"
    }
}

private struct ProviderUsageBar: View {
    let value: Double
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(tint)
                    .frame(width: geometry.size.width * min(100, max(0, value)) / 100)
            }
        }
        .frame(height: 5)
        .accessibilityLabel("Remaining usage")
        .accessibilityValue("\(Int(value.rounded())) percent")
    }
}

private func providerColor(for family: ProviderFamily?) -> Color {
    switch family {
    case .claude:
        Color(red: 0.85, green: 0.47, blue: 0.34)
    case .chatGPT:
        Color(red: 0.06, green: 0.60, blue: 0.47)
    case .grok:
        Color(nsColor: .labelColor)
    case .openCode:
        Color(red: 0.24, green: 0.48, blue: 0.88)
    case nil:
        .accentColor
    }
}

private func color(for remaining: Double) -> Color {
    switch remaining {
    case 50...: .green
    case 20..<50: .orange
    default: .red
    }
}
