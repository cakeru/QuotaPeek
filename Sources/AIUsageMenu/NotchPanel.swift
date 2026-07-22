import AppKit
import SwiftUI

@MainActor
final class NotchPanelModel: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "notchModeEnabled")
            if !isEnabled, isExpanded { isExpanded = false }
            onStateChange?()
        }
    }
    @Published var isExpanded = false {
        didSet { onStateChange?() }
    }
    @Published var topInset: CGFloat = 32
    @Published var compactWidth: CGFloat = 180

    var onStateChange: (() -> Void)?

    init() {
        if UserDefaults.standard.object(forKey: "notchModeEnabled") == nil {
            isEnabled = true
        } else {
            isEnabled = UserDefaults.standard.bool(forKey: "notchModeEnabled")
        }
    }
}

struct NotchLayout {
    static let expandedWidth: CGFloat = 304
    static let expandedHeight: CGFloat = 720
    static let meterHeight: CGFloat = 28

    static func panelFrame(
        screenFrame: CGRect,
        topInset: CGFloat,
        compactWidth: CGFloat,
        expanded: Bool
    ) -> CGRect {
        let width = expanded ? expandedWidth : compactWidth
        let availableHeight = max(120, screenFrame.height - 20)
        let height = expanded
            ? min(expandedHeight, availableHeight)
            : max(24, topInset) + meterHeight
        return CGRect(
            x: screenFrame.midX - width / 2,
            y: screenFrame.maxY - height,
            width: width,
            height: height)
    }
}

@MainActor
final class NotchPanelController: NSObject, NSWindowDelegate {
    private let store: UsageStore
    private let model: NotchPanelModel
    private let panel: NotchPanel

    init(store: UsageStore, model: NotchPanelModel) {
        self.store = store
        self.model = model
        self.panel = NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        super.init()

        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [
            .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
        ]
        panel.contentViewController = NSHostingController(
            rootView: NotchPanelView(store: store, model: model))

        model.onStateChange = { [weak self] in self?.applyState(animated: true) }
        _ = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyState(animated: false) }
        }
        applyState(animated: false)
    }

    private func applyState(animated: Bool) {
        guard model.isEnabled else {
            panel.orderOut(nil)
            return
        }
        let screen = preferredScreen()
        updateGeometry(from: screen)
        let frame = NotchLayout.panelFrame(
            screenFrame: screen.frame,
            topInset: model.topInset,
            compactWidth: model.compactWidth,
            expanded: model.isExpanded)
        panel.setFrame(frame, display: true, animate: animated)
        panel.orderFrontRegardless()
    }

    private func preferredScreen() -> NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
            ?? NSScreen.main
            ?? NSScreen.screens[0]
    }

    private func updateGeometry(from screen: NSScreen) {
        let menuBarHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        model.topInset = max(menuBarHeight, screen.safeAreaInsets.top)
        if let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            model.compactWidth = max(180, right.minX - left.maxX + 24)
        } else {
            model.compactWidth = 180
        }
    }
}

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct NotchPanelView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var model: NotchPanelModel

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    model.isExpanded.toggle()
                }
            } label: {
                notchHeader
            }
            .buttonStyle(.plain)

            if model.isExpanded {
                UsagePanel(store: store, notchModel: model)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(model.isExpanded ? Color(nsColor: .windowBackgroundColor) : .clear)
        .clipShape(
            UnevenRoundedRectangle(
                bottomLeadingRadius: model.isExpanded ? 18 : 12,
                bottomTrailingRadius: model.isExpanded ? 18 : 12))
    }

    private var notchHeader: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: model.topInset)

            HStack(spacing: 7) {
                Image(systemName: topFamily?.symbol ?? "gauge.with.dots.needle.50percent")
                    .font(.caption.weight(.semibold))

                Text(topEntry?.providerName ?? "QuotaPeek")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(store.menuBarText)
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(meterColor)

                Image(systemName: model.isExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(.horizontal, 12)
            .frame(height: NotchLayout.meterHeight)
        }
        .foregroundStyle(.white)
        .background(.black)
    }

    private var topEntry: UsageEntry? { store.entries.first }

    private var topFamily: ProviderFamily? {
        topEntry.flatMap { ProviderFamily.family(for: $0.providerID) }
    }

    private var meterColor: Color {
        guard let remaining = topEntry?.lowestRemainingPercent else { return .white.opacity(0.65) }
        switch remaining {
        case 50...: return .green
        case 20..<50: return .orange
        default: return .red
        }
    }
}
