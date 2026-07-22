import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(store: UsageStore, notchModel: NotchPanelModel) {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 570),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false)
            window.title = "QuotaPeek Settings"
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.moveToActiveSpace]
            window.delegate = self
            self.window = window
        }
        window?.contentViewController = NSHostingController(
            rootView: QuotaPeekSettingsView(store: store, notchModel: notchModel))
        window?.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
    }

    func close() {
        window?.close()
    }
}

private struct QuotaPeekSettingsView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var notchModel: NotchPanelModel
    @State private var requestedFallback: ProviderFamily?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                settingsSection("Platforms", detail: "Only enabled platforms are read or displayed.") {
                    ForEach(ProviderFamily.allCases, id: \.self) { family in
                        Toggle(isOn: providerBinding(family)) {
                            HStack(spacing: 9) {
                                ProviderLogo(family: family)
                                    .frame(width: 20, height: 20)
                                Text(family.displayName)
                            }
                        }
                    }
                }

                settingsSection(
                    "Fallback access",
                    detail: "Optional. Used only when the primary local source cannot provide quota data."
                ) {
                    ForEach([ProviderFamily.claude, .chatGPT, .grok], id: \.self) { family in
                        Toggle("\(family.displayName) fallback", isOn: fallbackBinding(family))
                            .disabled(!store.isProviderEnabled(family))
                    }
                }

                settingsSection("Display") {
                    Toggle("Show Notch meter", isOn: Binding(
                        get: { notchModel.isEnabled },
                        set: { notchModel.isEnabled = $0 }))
                }

                settingsSection(
                    "OpenCode accounts",
                    detail: "Each additional account uses an isolated local profile and database."
                ) {
                    HStack {
                        Text("\(store.openCodeProfiles.count) additional account\(store.openCodeProfiles.count == 1 ? "" : "s")")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Add Account") {
                            OpenCodeAccountWindowController.shared.show(store: store)
                        }
                        .disabled(!store.isProviderEnabled(.openCode))
                    }
                }

                Divider()

                HStack {
                    Button("Quit QuotaPeek") { NSApplication.shared.terminate(nil) }
                    Spacer()
                    Button("Done") { SettingsWindowController.shared.close() }
                }
            }
            .padding(22)
        }
        .frame(width: 420, height: 570)
        .alert(
            "Enable \(requestedFallback?.displayName ?? "provider") fallback access?",
            isPresented: Binding(
                get: { requestedFallback != nil },
                set: { if !$0 { requestedFallback = nil } })
        ) {
            Button("Cancel", role: .cancel) { requestedFallback = nil }
            Button("Enable") {
                if let family = requestedFallback {
                    store.setSessionReaderEnabled(true, for: family)
                }
                requestedFallback = nil
            }
        } message: {
            Text(fallbackWarning(for: requestedFallback ?? .claude))
        }
    }

    @ViewBuilder
    private func settingsSection<Content: View>(
        _ title: String,
        detail: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func providerBinding(_ family: ProviderFamily) -> Binding<Bool> {
        Binding(
            get: { store.isProviderEnabled(family) },
            set: { store.setProviderEnabled($0, for: family) })
    }

    private func fallbackBinding(_ family: ProviderFamily) -> Binding<Bool> {
        Binding(
            get: { store.isSessionReaderEnabled(for: family) },
            set: { enabled in
                if enabled {
                    requestedFallback = family
                } else {
                    store.setSessionReaderEnabled(false, for: family)
                }
            })
    }

    private func fallbackWarning(for family: ProviderFamily) -> String {
        let source: String
        let destination: String
        switch family {
        case .claude:
            source = "Claude Code OAuth, then the active claude.ai Chrome session when OAuth is unavailable"
            destination = "Anthropic-owned"
        case .chatGPT:
            source = "a local Codex access token only if the ChatGPT app's Codex service fails"
            destination = "OpenAI-owned"
        case .grok:
            source = "Chrome's encrypted Grok session"
            destination = "Grok-owned"
        case .openCode:
            source = "local session data"
            destination = "provider-owned"
        }
        return "QuotaPeek will read \(source) and send it only to fixed \(destination) HTTPS endpoints. Secrets stay in memory and are never logged or stored by this app."
    }
}
