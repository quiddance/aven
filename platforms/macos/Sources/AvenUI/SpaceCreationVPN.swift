import AvenCore
import AvenKit
import SwiftUI

struct SpaceCreationVPN: View {
    @ObservedObject var vpn: SpaceVPN
    @Binding var settings: SpaceVPNSettings
    @State private var editing: VPNConnection?
    @State private var newConnectionID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $settings.enabled) {
                Label("Use VPN", avenSymbol: "network").font(.system(size: 13, weight: .medium))
            }.toggleStyle(.switch).controlSize(.small)
                .disabled(!vpn.available || vpn.configurationFailure != nil)
                .onChange(of: settings.enabled) {
                    if settings.enabled && settings.connectionID == nil {
                        settings.connectionID = vpn.connections.first?.id
                    }
                }
            if settings.enabled {
                Menu {
                    Picker("Connection", selection: $settings.connectionID) {
                        Text("Choose a connection").tag(Optional<UUID>.none)
                        ForEach(vpn.connections) { Text($0.name).tag(Optional($0.id)) }
                    }.pickerStyle(.inline)
                    Divider()
                    Button("New VPN Connection…") {
                        let connection = VPNConnection()
                        newConnectionID = connection.id
                        editing = connection
                    }
                } label: {
                    HStack {
                        Text(vpn.connections.first { $0.id == settings.connectionID }?.name ?? "Choose a connection")
                            .lineLimit(1)
                        Spacer()
                        Image(avenSymbol: "chevron.down", size: 10)
                    }.font(.system(size: 13)).padding(12)
                        .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8))
                }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(AvenButtonStyle(layout: .row))
                    .accessibilityLabel("VPN connection")
                Picker("While disconnected", selection: $settings.disconnectedTraffic) {
                    Text("Block traffic").tag(SpaceVPNSettings.DisconnectedTraffic.block)
                    Text("Allow normal internet").tag(SpaceVPNSettings.DisconnectedTraffic.allowDirect)
                }
                Text("Shared profile services and extensions also use this VPN. Conflicting VPNs block their traffic.")
                    .font(.caption).foregroundStyle(Color.primary.opacity(0.72)).fixedSize(
                        horizontal: false, vertical: true)
            }
            if !vpn.available {
                Text("Space VPN isn’t available in this build.").font(.caption).foregroundStyle(
                    Color.primary.opacity(0.72))
            }
            if let failure = vpn.configurationFailure { VPNInlineError(message: failure) }
        }
        .sheet(item: $editing) { VPNConnectionEditor(vpn: vpn, connection: $0) }
        .onChange(of: vpn.connections) {
            if let id = newConnectionID, vpn.connections.contains(where: { $0.id == id }) {
                settings.connectionID = id
                newConnectionID = nil
            }
        }
    }
}
