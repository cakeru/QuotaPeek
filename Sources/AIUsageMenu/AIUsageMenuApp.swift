import SwiftUI

@main
struct QuotaPeekApp: App {
    @NSApplicationDelegateAdaptor(AIUsageMenuAppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            UsagePanel(store: appDelegate.store, notchModel: appDelegate.notchModel)
        } label: {
            MenuBarMeterLabel(store: appDelegate.store)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AIUsageMenuAppDelegate: NSObject, NSApplicationDelegate {
    let store = UsageStore()
    let notchModel = NotchPanelModel()
    private var notchController: NotchPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        notchController = NotchPanelController(store: store, model: notchModel)
        store.start()
    }
}

private struct MenuBarMeterLabel: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "gauge.with.dots.needle.50percent")
            Text(store.menuBarText)
        }
    }
}
