import AppKit
import SwiftUI

@MainActor
final class OpenCodeAccountWindowController: NSObject, NSWindowDelegate {
    static let shared = OpenCodeAccountWindowController()

    private var window: NSWindow?

    func show(store: UsageStore) {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false)
            window.title = "QuotaPeek — Add OpenCode Account"
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.moveToActiveSpace]
            window.delegate = self
            self.window = window
        }

        let suggestedLabel = "OpenCode \(store.openCodeProfiles.count + 2)"
        window?.contentViewController = NSHostingController(rootView: AddOpenCodeAccountView(
            suggestedLabel: suggestedLabel,
            onCancel: { [weak self] in self?.window?.close() },
            onAdd: { [weak self, weak store] label, apiKey in
                guard let store else { return }
                try store.addOpenCodeProfile(label: label, apiKey: apiKey)
                self?.window?.close()
            }))
        window?.center()
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
    }
}

private struct AddOpenCodeAccountView: View {
    @State private var label: String
    @State private var apiKey = ""
    @State private var errorMessage: String?
    let onCancel: () -> Void
    let onAdd: (String, String) throws -> Void

    init(
        suggestedLabel: String,
        onCancel: @escaping () -> Void,
        onAdd: @escaping (String, String) throws -> Void
    ) {
        self._label = State(initialValue: suggestedLabel)
        self.onCancel = onCancel
        self.onAdd = onAdd
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add OpenCode account")
                    .font(.headline)
                Text("Sign in to the other account, create its OpenCode Go key, then paste it here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Link(destination: URL(string: "https://opencode.ai/auth")!) {
                Label("Open OpenCode login", systemImage: "safari")
            }
            .buttonStyle(.bordered)

            VStack(alignment: .leading, spacing: 6) {
                Text("Account name")
                    .font(.caption.weight(.medium))
                TextField("Work or Personal", text: $label)
                    .textFieldStyle(.roundedBorder)

                Text("OpenCode Go API key")
                    .font(.caption.weight(.medium))
                    .padding(.top, 4)
                SecureField("Paste key", text: $apiKey)
                    .textFieldStyle(.roundedBorder)
            }

            Text("The key is written once to this account's private OpenCode auth file with owner-only permissions. It is never placed in app preferences or logs.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                Button("Add Account") {
                    do {
                        try onAdd(label, apiKey)
                        apiKey = ""
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || apiKey.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380, height: 420)
    }
}
