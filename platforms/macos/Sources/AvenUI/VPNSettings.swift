import AppKit
import AvenCore
import AvenKit
import SwiftUI

struct VPNButton: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var vpn: SpaceVPN
    var spaceID: UUID? = nil
    @State private var presented = false
    @State private var editing: VPNConnection?
    @Environment(\.pageOpacity) private var opacity
    private var space: UUID { spaceID ?? store.space.id }
    private var status: SpaceVPN.Status { vpn.status(for: space) }
    var body: some View {
        Group {
            if vpn.settings(for: space).enabled { control }
        }
        .sheet(item: $editing) { VPNConnectionEditor(vpn: vpn, connection: $0) }
        .onChange(of: space) { presented = false }
        .onChange(of: vpn.settings(for: space).enabled) { if !$0 { presented = false } }
    }
    private var control: some View {
        Button {
            presented.toggle()
        } label: {
            VPNIndicator(status: status)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(36), radius: 18))
        .background(Color(nsColor: .windowBackgroundColor), in: Circle())
        .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
        .help("Space VPN · \(status.title)")
        .accessibilityLabel("Space VPN")
        .accessibilityValue(status.title)
        .opacity(opacity)
        .avenPopover(isPresented: $presented, edge: .bottom) {
            ViewThatFits(in: .vertical) {
                controls
                ScrollView { controls }.scrollBounceBehavior(.basedOnSize)
            }.frame(width: 340)
        }
    }
    private var controls: some View {
        SpaceVPNControls(store: store, vpn: vpn, spaceID: space) { connection in
            presented = false
            editing = connection
        }
    }
}

struct VPNIndicator: View {
    let status: SpaceVPN.Status
    var body: some View {
        Image(avenSymbol: vpnSymbol(status), size: 16, weight: .medium)
            .foregroundStyle(status == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .frame(width: 36, height: 36)
            .overlay(alignment: .bottomTrailing) {
                if status == .connected {
                    Circle().fill(.green).frame(width: 7, height: 7)
                        .overlay { Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2) }
                }
            }
            .accessibilityHidden(true)
    }
}

struct SpaceVPNControls: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var vpn: SpaceVPN
    let spaceID: UUID
    var editConnection: ((VPNConnection) -> Void)? = nil
    @State private var editing: VPNConnection?
    @State private var details = false
    private var settings: SpaceVPNSettings { vpn.settings(for: spaceID) }
    private var status: SpaceVPN.Status { vpn.status(for: spaceID) }
    private var connection: VPNConnection? { vpn.connections.first { $0.id == settings.connectionID } }
    private func setting<Value>(_ key: WritableKeyPath<SpaceVPNSettings, Value>) -> Binding<Value> {
        Binding(
            get: { settings[keyPath: key] },
            set: { value in
                var next = settings
                next[keyPath: key] = value
                vpn.setSettings(next, for: spaceID)
            })
    }
    var body: some View {
        content(authentication: vpn.authentication(for: spaceID))
            .sheet(item: $editing) { VPNConnectionEditor(vpn: vpn, connection: $0) }
    }
    func content(authentication: SpaceVPN.Authentication?) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("VPN").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(store.workspace.spaces.first(where: { $0.id == spaceID })?.name ?? "Space")
                        .font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.65)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Toggle("Use VPN in this Space", isOn: setting(\.enabled))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .disabled(!vpn.available || store.isSpaceLocked(spaceID) || vpn.configurationFailure != nil)
            }
            connectionMenu
            if settings.enabled {
                if let authentication {
                    VPNAuthenticationFields(vpn: vpn, form: authentication).id(authentication.id)
                } else {
                    Label(status.title, avenSymbol: vpnSymbol(status))
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                    connectionAction
                }
            }
            if !vpn.available && authentication == nil {
                Text("Space VPN isn’t available in this build.").font(.caption).foregroundStyle(
                    Color.primary.opacity(0.65))
            }
            if let failure = vpn.configurationFailure {
                VPNInlineError(message: failure).textSelection(.enabled)
            }
            if let error = vpn.error {
                HStack(alignment: .top, spacing: 8) {
                    VPNInlineError(message: error)
                    Spacer(minLength: 0)
                    Button {
                        vpn.clearError()
                    } label: {
                        Image(avenSymbol: "xmark", size: 10)
                    }
                    .buttonStyle(AvenButtonStyle(layout: .icon(20)))
                    .foregroundStyle(.red)
                    .help("Dismiss VPN error").accessibilityLabel("Dismiss VPN error")
                }
            }
            Divider()
            DisclosureGroup(isExpanded: $details) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("While disconnected").font(.caption).foregroundStyle(Color.primary.opacity(0.65))
                        Picker("While disconnected", selection: setting(\.disconnectedTraffic)) {
                            Text("Block traffic").tag(SpaceVPNSettings.DisconnectedTraffic.block)
                            Text("Allow normal internet").tag(SpaceVPNSettings.DisconnectedTraffic.allowDirect)
                        }.labelsHidden().frame(maxWidth: .infinity)
                    }
                    Text(
                        "Shared background services and extensions use this VPN when the profile’s VPN Spaces agree. Different VPNs block shared background traffic."
                    )
                    .font(.caption).foregroundStyle(Color.primary.opacity(0.65)).fixedSize(
                        horizontal: false, vertical: true)
                }.padding(.top, 12)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Connection settings").font(.system(size: 12, weight: .medium))
                    Text(
                        settings.disconnectedTraffic == .block
                            ? "Block traffic while disconnected" : "Allow normal internet while disconnected"
                    )
                    .font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.padding(16)
    }
    private var connectionMenu: some View {
        Menu {
            Picker("Connection", selection: setting(\.connectionID)) {
                Text("No connection").tag(Optional<UUID>.none)
                ForEach(vpn.connections) { Text($0.name).tag(Optional($0.id)) }
            }.pickerStyle(.inline)
            Divider()
            if let connection { Button("Edit Connection…") { edit(connection) } }
            Button("New VPN Connection…") { edit(VPNConnection()) }
        } label: {
            HStack(spacing: 10) {
                Image(avenSymbol: "network", size: 15).foregroundStyle(Color.primary.opacity(0.65))
                Text(connection?.name ?? "Choose a connection").font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 8)
                Image(avenSymbol: "chevron.down", size: 10).foregroundStyle(Color.primary.opacity(0.65))
            }.padding(.horizontal, 12).frame(height: 40)
                .background(.primary.opacity(0.055), in: .rect(cornerRadius: 9))
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AvenButtonStyle(layout: .row, radius: 9))
        .accessibilityLabel("VPN connection").accessibilityValue(connection?.name ?? "None")
        .help(connection?.gateway ?? "Choose or add a VPN connection")
    }
    @ViewBuilder private var connectionAction: some View {
        switch status {
        case .connected, .connecting, .authenticating:
            Button("Disconnect") { vpn.disconnect(spaceID) }
                .buttonStyle(.bordered).controlSize(.large).frame(maxWidth: .infinity, alignment: .trailing)
        case .disconnecting:
            ProgressView().controlSize(.small).accessibilityLabel("Disconnecting")
        default:
            Button("Connect") { vpn.connect(spaceID) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .disabled(settings.connectionID == nil || !vpn.available)
        }
    }
    private func edit(_ connection: VPNConnection) {
        if let editConnection { editConnection(connection) } else { editing = connection }
    }
}
struct VPNSettings: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var vpn: SpaceVPN
    @State private var editing: VPNConnection?
    @State private var selected: UUID?
    var body: some View {
        SettingsGroup("Space VPN") {
            if let error = vpn.error {
                Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Text(
                "Route a Space through your corporate VPN while keeping the rest of your browsing on its own connection."
            )
            .font(.callout).foregroundStyle(.secondary)
            ForEach(vpn.connections) { connection in
                HStack(spacing: 12) {
                    Image(avenSymbol: "lock.shield").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(connection.name).fontWeight(.medium).lineLimit(1)
                        Text(connection.gateway).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(
                            .middle)
                    }
                    Spacer(minLength: 8)
                    Button("Edit") { editing = connection }
                }
            }
            Button("Add VPN Connection…") { editing = VPNConnection() }
            Divider()
            ForEach(store.presentationWorkspace.spaces) { space in
                HStack {
                    Text(space.name).lineLimit(1)
                    Spacer()
                    Text(vpn.status(for: space.id).title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Button("Configure") { selected = space.id }.disabled(store.isSpaceLocked(space.id))
                }
            }
        }
        .sheet(item: $editing) { VPNConnectionEditor(vpn: vpn, connection: $0) }
        .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
            if let selected {
                VStack(spacing: 0) {
                    ScrollView { SpaceVPNControls(store: store, vpn: vpn, spaceID: selected) }
                    HStack {
                        Spacer(); Button("Done") { self.selected = nil }.keyboardShortcut(.cancelAction)
                    }.padding(16)
                }.frame(width: 420).frame(maxHeight: 650)
            }
        }
    }
}

struct VPNConnectionEditor: View {
    @ObservedObject var vpn: SpaceVPN
    @State var connection: VPNConnection
    @Environment(\.dismiss) private var dismiss
    private enum Field: Hashable { case name, gateway, username, password }
    @FocusState private var focused: Field?
    @State private var advanced = false
    @State private var remember = false
    @State private var storedLogin: VPNLogin?
    @State private var username = ""
    @State private var password = ""
    @State private var loadingLogin = true
    @State private var saving = false
    @State private var loginError: String?
    private var existing: Bool { vpn.connections.contains { $0.id == connection.id } }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(avenSymbol: "lock.shield", size: 24)
                    .frame(width: 44, height: 44)
                    .background(.primary.opacity(0.06), in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                Text(existing ? "Edit VPN connection" : "New VPN connection")
                    .font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 16) {
                        field("Name", prompt: "Work VPN", value: $connection.name, focus: .name)
                        field(
                            "Server address", prompt: "https://vpn.example.com", value: $connection.gateway,
                            focus: .gateway
                        )
                        Divider()
                        HStack {
                            Text("VPN protocol").font(.callout.weight(.medium))
                            Spacer(minLength: 8)
                            Picker("VPN protocol", selection: $connection.service) {
                                ForEach(VPNConnection.Service.allCases) { Text($0.title).tag($0) }
                            }.labelsHidden().fixedSize()
                        }
                        Text("No additional VPN app required.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(16).settingsSurface()
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Save login in Keychain").accessibilityHidden(true)
                            Spacer(minLength: 8)
                            if loadingLogin {
                                ProgressView().controlSize(.small).accessibilityLabel("Loading saved login")
                            } else {
                                Toggle("Save login in Keychain", isOn: $remember)
                                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            }
                        }
                        if remember, storedLogin != nil {
                            field("Username", prompt: "Username", value: $username, focus: .username)
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Password").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                SecureField("Password", text: $password)
                                    .textFieldStyle(.plain).font(.system(size: 13))
                                    .focused($focused, equals: .password).accessibilityLabel("VPN password")
                                    .padding(.horizontal, 10).frame(height: 36)
                                    .background(.primary.opacity(0.045), in: .rect(cornerRadius: 8))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(
                                                focused == .password ? Color.accentColor : .clear, lineWidth: 2
                                            )
                                            .allowsHitTesting(false)
                                    }
                            }
                            Text("Used automatically when you connect. Changes are stored only on this Mac.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(
                                remember
                                    ? "You’ll be asked for your login when you connect. It will be saved after a successful sign-in."
                                    : storedLogin != nil
                                        ? "Your saved login will be removed when you save. You’ll be asked when you connect."
                                        : "You’ll be asked for your login when you connect. It won’t be saved."
                            )
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        if let loginError {
                            Text(loginError).font(.caption).foregroundStyle(.red)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(16).settingsSurface()
                    DisclosureGroup("Advanced", isExpanded: $advanced) {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle(
                                "Keep connection alive",
                                isOn: Binding(
                                    get: { connection.keepAlive == true }, set: { connection.keepAlive = $0 }
                                )
                            ).toggleStyle(.switch).controlSize(.small)
                            Text(
                                "Send a small ping through the VPN every 30 seconds to help prevent idle disconnects. Server session limits still apply."
                            )
                            .font(.caption).foregroundStyle(.secondary)
                            Divider().padding(.vertical, 6)
                            Toggle("Use TLS only", isOn: $connection.disableUDP).toggleStyle(.switch).controlSize(
                                .small)
                            Text("Disable UDP transport for networks that block it.")
                                .font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                    }.font(.callout)
                    if let error = vpn.error {
                        Label(error, avenSymbol: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }.padding(20)
            }.frame(maxHeight: 520)
            Divider()
            HStack(spacing: 10) {
                if existing {
                    Button("Remove", role: .destructive) {
                        if vpn.removeConnection(connection.id) { dismiss() }
                    }.buttonStyle(AvenButtonStyle()).foregroundStyle(.red)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).controlSize(.large).keyboardShortcut(
                    .cancelAction)
                Button("Save") {
                    saving = true
                    connection.rememberLogin = remember
                    let login = remember && storedLogin != nil ? VPNLogin(username: username, password: password) : nil
                    Task {
                        if await vpn.saveConnection(connection, savedLogin: login) { dismiss() }
                        saving = false
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .disabled(
                    !connection.isValid || loadingLogin || saving || loginError != nil
                        || (remember && storedLogin != nil && !VPNLogin(username: username, password: password).isValid)
                )
            }.padding(16)
        }.frame(width: 440)
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .onAppear {
                focused = .name; advanced = connection.disableUDP || connection.keepAlive == true
            }
            .task {
                let requested = connection
                do {
                    let login = try await vpn.savedLogin(for: requested)
                    guard !Task.isCancelled, connection.gateway == requested.gateway,
                        connection.service == requested.service
                    else { loadingLogin = false; return }
                    storedLogin = login
                    username = login?.username ?? ""
                    password = login?.password ?? ""
                    remember = connection.rememberLogin ?? (login != nil)
                } catch { loginError = error.localizedDescription }
                loadingLogin = false
            }
            .onChange(of: connection.gateway) { _, _ in clearLogin() }
            .onChange(of: connection.service) { _, _ in clearLogin() }
            .onDisappear {
                username = ""; password = ""; storedLogin = nil
            }
    }

    private func clearLogin() {
        storedLogin = nil
        username = ""
        password = ""
    }

    private func field(_ title: String, prompt: String, value: Binding<String>, focus: Field) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: value).textFieldStyle(.plain).font(.system(size: 13))
                .focused($focused, equals: focus).accessibilityLabel(title)
                .padding(.horizontal, 10).frame(height: 36)
                .background(.primary.opacity(0.045), in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(focused == focus ? Color.accentColor : .clear, lineWidth: 2)
                        .allowsHitTesting(false)
                }
        }
    }
}

struct VPNAuthenticationFields: View {
    @ObservedObject var vpn: SpaceVPN
    let form: SpaceVPN.Authentication
    @State private var values: [String: String] = [:]
    @FocusState private var focused: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Sign in").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(form.gateway).font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.65))
                    .lineLimit(1).truncationMode(.middle).help(form.gateway).textSelection(.enabled)
                if let message = form.message, !message.isEmpty {
                    Text(message).font(.system(size: 12)).foregroundStyle(Color.primary.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                }
            }
            if let error = form.error, !error.isEmpty {
                VPNInlineError(message: error)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(form.fields) { field in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(field.label.trimmingCharacters(in: CharacterSet(charactersIn: ":： ")))
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.primary.opacity(0.65))
                            .fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
                        let value = Binding(
                            get: { values[field.name] ?? field.value }, set: { values[field.name] = $0 })
                        if !field.choices.isEmpty {
                            Picker(field.label, selection: value) {
                                ForEach(field.choices) { Text($0.label).tag($0.value) }
                            }.labelsHidden().controlSize(.large).frame(maxWidth: .infinity)
                        } else {
                            Group {
                                if field.secret {
                                    SecureField(field.label, text: value)
                                } else {
                                    TextField(field.label, text: value)
                                }
                            }
                            .textFieldStyle(.plain).font(.system(size: 13))
                            .focused($focused, equals: field.name).onSubmit(submit)
                            .accessibilityLabel(field.label)
                            .padding(.horizontal, 10).frame(height: 34)
                            .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(focused == field.name ? Color.accentColor : .clear, lineWidth: 2)
                                    .allowsHitTesting(false)
                            }
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Button("Cancel") { vpn.cancelAuthentication(form.id) }.buttonStyle(.bordered)
                Spacer(minLength: 8)
                Button("Continue", action: submit).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }.controlSize(.large)
        }
        .onAppear {
            values = Dictionary(uniqueKeysWithValues: form.fields.map { ($0.name, $0.value) })
            focused = form.fields.first(where: { $0.choices.isEmpty })?.name
        }
    }
    private func submit() { vpn.answerAuthentication(form.id, values: values) }
}
struct VPNInlineError: View {
    let message: String
    var body: some View {
        Label {
            Text(message).foregroundStyle(Color.primary)
        } icon: {
            Image(avenSymbol: "exclamationmark.triangle").foregroundStyle(.red)
        }
        .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
    }
}

struct SpaceVPNMark: View {
    @ObservedObject var vpn: SpaceVPN
    let space: UUID
    let configure: () -> Void
    var body: some View {
        if vpn.settings(for: space).enabled {
            Button(action: configure) {
                Image(avenSymbol: vpnSymbol(vpn.status(for: space)), size: 11)
            }.buttonStyle(AvenButtonStyle(layout: .icon(22)))
                .help(vpn.status(for: space).title)
                .accessibilityLabel("Space VPN")
                .accessibilityValue(vpn.status(for: space).title)
        }
    }
}

private func vpnSymbol(_ status: SpaceVPN.Status) -> String {
    switch status {
    case .connected: "lock.shield"
    case .blocked: "exclamationmark.shield"
    case .off: "lock.open.fill"
    case .connecting, .disconnecting: "arrow.clockwise"
    case .authenticating: "key"
    case .directFallback: "network"
    }
}
