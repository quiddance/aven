import AvenKit
import SwiftUI

struct DebuggingSettings: View {
    @ObservedObject var store: AvenStore
    @State private var startupTimedOut = false

    private var enabled: Bool { store.engine?.remoteDebuggingEnabled == true }
    private var allowed: Bool { store.engine?.remoteDebuggingAllowed == true }
    private var address: String { store.engine?.remoteDebuggingAddress ?? "" }

    var body: some View {
        SettingsGroup("Developer tools") {
            SettingsToggle(
                "Allow remote debugging connections",
                isOn: Binding(
                    get: {
                        enabled
                    },
                    set: { enabled in
                        store.engine?.remoteDebuggingEnabled = enabled
                        store.objectWillChange.send()
                    })
            ).disabled(!allowed)
            Text(
                allowed
                    ? "When enabled, debugging lasts for this Aven session. Each connection requires your approval. Debugging tools can read and control tabs, including signed-in pages."
                    : "Remote debugging is unavailable or controlled by browser policy or launch options."
            )
            .font(.callout).foregroundStyle(.secondary)
            if enabled {
                if !address.isEmpty {
                    HStack {
                        Text("ws://\(address)/devtools/browser").font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer(minLength: 8)
                        Button("Copy Endpoint") {
                            store.copyLink(
                                "ws://\(address)/devtools/browser", confirmation: "Debugging endpoint copied")
                        }.buttonStyle(AvenButtonStyle())
                    }
                } else {
                    Text(
                        startupTimedOut
                            ? "The debugging server did not start. Turn it off and try again."
                            : "Starting the local debugging server…"
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: enabled) {
            startupTimedOut = false
            guard enabled else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            startupTimedOut = true
        }
    }
}
