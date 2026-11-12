import AvenKit
import SwiftUI

struct DebuggingSettings: View {
    @ObservedObject var store: AvenStore
    @State private var startupTimedOut = false

    private var presentation: RemoteDebuggingPresentation {
        RemoteDebuggingPresentation(
            enabled: store.engine?.remoteDebuggingEnabled == true,
            allowed: store.engine?.remoteDebuggingAllowed == true,
            address: store.engine?.remoteDebuggingAddress ?? "", timedOut: startupTimedOut)
    }

    var body: some View {
        SettingsGroup("Developer tools") {
            SettingsToggle(
                "Allow remote debugging connections",
                isOn: Binding(
                    get: {
                        presentation.enabled
                    },
                    set: { enabled in
                        guard presentation.allowed else { return }
                        store.engine?.remoteDebuggingEnabled = enabled
                        store.objectWillChange.send()
                    })
            ).disabled(!presentation.allowed)
            Text(
                presentation.allowed
                    ? "When enabled, debugging lasts for this Aven session. Each connection requires your approval. Debugging tools can read and control tabs, including signed-in pages."
                    : "Remote debugging is unavailable or controlled by browser policy or launch options."
            )
            .font(.callout).foregroundStyle(.secondary)
            switch presentation.status {
            case .off:
                EmptyView()
            case .endpoint(let endpoint):
                HStack {
                    Text(endpoint).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button("Copy Endpoint") {
                        store.copyLink(endpoint, confirmation: "Debugging endpoint copied")
                    }.buttonStyle(AvenButtonStyle())
                }
            case .starting:
                Text("Starting the local debugging server…").font(.callout).foregroundStyle(.secondary)
            case .timedOut:
                Text("The debugging server did not start. Turn it off and try again.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .task(id: presentation.enabled) {
            startupTimedOut = false
            guard presentation.enabled else { return }
            do { try await Task.sleep(for: RemoteDebuggingPresentation.timeout) } catch { return }
            startupTimedOut = true
        }
    }
}
