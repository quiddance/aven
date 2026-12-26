import AppKit
import AvenCore
import AvenKit
import SwiftUI

enum SpaceSheet: String, Identifiable {
    case space, profile, assignedProfile, folder, edit, icon, rename, theme, protection, liveFolders, vpn
    var id: String { rawValue }
    var isCreation: Bool { [.space, .profile, .assignedProfile].contains(self) }
    var title: String {
        switch self {
        case .space: "New Space"
        case .profile, .assignedProfile: "New Profile"
        case .folder: "New Folder"
        case .edit: "Edit Space"
        case .icon: "Change Space Icon"
        case .rename: "Rename Space"
        case .theme: "Edit Theme Color"
        case .protection: "Space Protection"
        case .liveFolders: "Live Folders"
        case .vpn: "Space VPN"
        }
    }
}

struct SpaceEditRequest: Identifiable {
    let kind: SpaceSheet
    let spaceID: UUID
    var id: String { kind.rawValue + spaceID.uuidString }
}

struct SpaceIcon: View {
    let symbol: String
    var body: some View {
        Group {
            if AvenIconCatalog.commands(for: symbol) != nil {
                Image(avenSymbol: symbol)
            } else {
                Text(symbol)
            }
        }.accessibilityHidden(true)
    }
}

struct SpaceActions: View {
    @ObservedObject var store: AvenStore
    let space: AvenSpace
    let edit: (SpaceSheet, UUID) -> Void
    let remove: (AvenSpace) -> Void
    var body: some View {
        Button("Change Space Icon…") { edit(.icon, space.id) }.disabled(store.isSpaceLocked(space.id))
        Button("Rename Space…") { edit(.rename, space.id) }.disabled(store.isSpaceLocked(space.id))
        Button("Edit Theme Color…") { edit(.theme, space.id) }.disabled(store.isSpaceLocked(space.id))
        Menu("Set Profile") {
            ForEach(store.presentationWorkspace.profileMenuRows(inSpace: space.id)) { profile in
                Toggle(
                    isOn: Binding(
                        get: { profile.selected },
                        set: { if $0 { store.assignProfile(profile.id, toSpace: space.id) } })
                ) {
                    Label {
                        Text(profile.title)
                    } icon: {
                        SpaceIcon(symbol: profile.icon ?? "person.crop.circle.fill")
                    }
                }
            }
            Divider()
            Button("New Profile…") { edit(.assignedProfile, space.id) }
        }.disabled(space.protection != nil)
        Button("Space VPN…") { edit(.vpn, space.id) }.disabled(store.isSpaceLocked(space.id))
        Divider()
        Button("New Folder…") { edit(.folder, space.id) }.disabled(store.isSpaceLocked(space.id))
        Menu("Live Folders") {
            let sources = store.availableLiveFolders(inSpace: space.id)
            ForEach(Array(sources.enumerated()), id: \.element.connectionID) { _, source in
                let shown = space.folders.contains { $0.live?.connectionID == source.connectionID }
                Button {
                    store.showLiveFolder(source, inSpace: space.id)
                } label: {
                    if shown {
                        Label(source.service.rawValue, avenSymbol: "checkmark")
                    } else {
                        Text(source.service.rawValue)
                    }
                }.disabled(shown)
            }
            if !sources.isEmpty { Divider() }
            Button("Live Folder Settings…") { edit(.liveFolders, space.id) }
        }.disabled(store.isSpaceLocked(space.id))
        Divider()
        #if AVEN_FOLIO_SHARING
            Button("Share Space…") { CollectionSharing.share(.space, in: space.id, store: store) }
                .disabled(store.isPrivate || space.protection != nil)
            Button("Shared Links…") { CollectionSharing.manage(store) }
                .disabled(store.isPrivate || store.isSpaceLocked(store.space.id))
            let shareTitle = "Copy or Send Web Links"
        #else
            let shareTitle = "Share Space"
        #endif
        Menu(shareTitle) {
            Button("Copy Web Links") { store.copySpaceLinks(space.id) }
            if let text = store.spaceSharingText(space.id) {
                let services = NSSharingService.sharingServices(forItems: [text])
                if !services.isEmpty { Divider() }
                ForEach(Array(services.enumerated()), id: \.offset) { _, service in
                    Button(service.title) {
                        if let current = store.spaceSharingText(space.id) { service.perform(withItems: [current]) }
                    }
                }
            }
        }.disabled(store.spaceSharingText(space.id) == nil)
        Menu("Export “\(space.name)” into Folder") {
            ForEach(store.presentationWorkspace.spaces.filter { $0.id != space.id }) { target in
                Button(target.name) { store.exportSpace(space.id, toSpace: target.id) }
                    .disabled(store.isSpaceLocked(target.id))
            }
        }.disabled(!store.presentationWorkspace.canExportSpace(space))
        Divider()
        Button("Manage Spaces…") { store.spacesManagerPresented = true }
        Divider()
        if space.protection == nil {
            Button("Make Space Private…") { edit(.protection, space.id) }.disabled(store.isPrivate)
        } else {
            if store.isSpaceLocked(space.id) {
                Button("Unlock Private Space…") {
                    store.selectSpace(space.id); store.spacesManagerPresented = false
                }
            } else {
                Button("Lock Private Space") { store.privateSpaces.lock(space.id) }
            }
            Button("Protection Settings…") { edit(.protection, space.id) }
        }
        Divider()
        Button("Delete Space") { remove(space) }.disabled(
            !store.presentationWorkspace.canDeleteSpace || space.protection != nil)
    }
}

struct SpaceMenu: View {
    @ObservedObject var store: AvenStore
    let space: AvenSpace
    let edit: (SpaceSheet, UUID) -> Void
    let remove: (AvenSpace) -> Void
    var body: some View {
        Menu {
            SpaceActions(store: store, space: space, edit: edit, remove: remove)
        } label: {
            Image(avenSymbol: "ellipsis")
        }.menuStyle(.button).menuIndicator(.hidden)
            .buttonStyle(AvenButtonStyle(layout: .icon(28)))
            .help("Space Settings").accessibilityLabel("Settings for \(space.name)")
            .modifier(SidebarSecondaryControl())
    }
}

extension Color {
    init(spaceHex: String?) {
        let value = UInt32(spaceHex?.dropFirst() ?? "", radix: 16) ?? 0x777777
        self.init(
            red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
            blue: Double(value & 255) / 255)
    }
    var spaceHex: String {
        let color = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(
            format: "#%02X%02X%02X", Int((color.redComponent * 255).rounded()),
            Int((color.greenComponent * 255).rounded()), Int((color.blueComponent * 255).rounded()))
    }
}

struct SpaceSettings: View {
    let kind: SpaceSheet
    @ObservedObject var store: AvenStore
    let spaceID: UUID
    @Environment(\.dismiss) private var dismiss
    private let onDismiss: (() -> Void)?
    @State private var name: String
    @State private var symbol: String
    @State private var choosingIcon = false
    @State private var network = SpaceVPNSettings()
    @ObservedObject private var vpn: SpaceVPN
    @State private var profileID: UUID?
    @State private var newProfile = AvenProfile(name: "", icon: "person.crop.circle.fill")
    @ObservedObject private var access: PrivateSpaces
    @State private var privateSpace = false
    @State private var privateSpaceID = UUID()
    @State private var method: SpaceProtection
    @State private var secret = ""
    @State private var confirmation = ""
    @State private var passwordFallback = true
    @State private var consent = PortablePasswordConsent()
    @State private var task: Task<Void, Never>?
    @State private var failure: String?

    init(kind: SpaceSheet, store: AvenStore, spaceID: UUID, privateSpace: Bool = false, dismiss: (() -> Void)? = nil) {
        onDismiss = dismiss
        vpn = store.spaceVPN
        _symbol = State(initialValue: kind == .space ? "circle.fill" : "person.crop.circle.fill")
        self.kind = kind
        self.store = store
        self.spaceID = spaceID
        _privateSpace = State(initialValue: kind == .space && privateSpace)
        access = store.privateSpaces
        _method = State(
            initialValue: store.privateSpaces.supportsHardwareBinding
                && store.privateSpaces.supportsDeviceAuthentication ? .deviceOwner : .password)
        let space = store.presentationWorkspace.spaces.first { $0.id == spaceID } ?? store.space
        _name = State(initialValue: "")
        let available = store.presentationWorkspace.profiles.filter {
            store.presentationWorkspace.protectedSpace(forProfile: $0.id) == nil
        }
        _profileID = State(
            initialValue: available.first(where: { $0.id == space.profileID })?.id ?? available.first?.id)
    }

    private var creatingProfile: Bool { profileID == newProfile.id }
    private var validName: Bool { !BrowserEditorInput.name(name).isEmpty }
    private var creatingPrivateSpace: Bool { kind == .space && privateSpace }
    private var busy: Bool { task != nil || (creatingPrivateSpace && access.pendingSpace != nil) }
    private var valid: Bool {
        validName
            && (!creatingProfile || creatingPrivateSpace || !BrowserEditorInput.name(newProfile.name).isEmpty)
            && (!network.enabled
                || (vpn.available && vpn.configurationFailure == nil
                    && vpn.connections.contains(where: { $0.id == network.connectionID })))
            && (!creatingPrivateSpace || validProtection)
    }
    private var validProtection: Bool {
        if !access.supportsHardwareBinding {
            return consent.allows(method, secret, confirmation)
        }
        return (method != .password && !passwordFallback)
            || (PrivateSpaces.acceptsSecret(secret) && secret == confirmation)
    }
    private var regularProfiles: [AvenProfile] {
        store.presentationWorkspace.profiles.filter {
            store.presentationWorkspace.protectedSpace(forProfile: $0.id) == nil
        }
    }

    var body: some View {
        if kind == .protection {
            SpaceProtectionSheet(store: store, spaceID: spaceID)
        } else if kind == .vpn {
            VStack(spacing: 0) {
                ScrollView { SpaceVPNControls(store: store, vpn: store.spaceVPN, spaceID: spaceID) }
                HStack {
                    Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }.padding(16)
            }.frame(width: 420).frame(maxHeight: 650)
        } else if kind == .liveFolders {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Live Folders").font(.title2.weight(.semibold))
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                }.padding(.horizontal, 28).padding(.vertical, 26)
                LiveFolderSettings(store: store, spaceID: spaceID)
            }.frame(width: 530, height: 600)
        } else {
            if kind.isCreation { creationForm } else { creationForm.frame(width: 460, height: 260) }
        }
    }

    private var subtitle: String {
        switch kind {
        case .space: "A place for your tabs, pins, and folders."
        case .assignedProfile: "This Space’s tabs will reopen with separate cookies and sign-ins."
        case .profile: "Separate sign-ins, history, and extensions, with a Space to get started."
        default: "Keep related pins together."
        }
    }

    private var creationForm: some View {
        CreationCard(title: creatingPrivateSpace ? "New Private Space" : kind.title, subtitle: subtitle) {
            VStack(alignment: .leading, spacing: 20) {
                CreationIdentity(name: $name, symbol: kind == .folder ? "folder" : symbol, submit: save).disabled(busy)
                if kind == .space {
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            choosingIcon.toggle()
                        } label: {
                            HStack(spacing: 8) {
                                Text("Icon").foregroundStyle(Color.primary.opacity(0.72))
                                Spacer()
                                SpaceIcon(symbol: symbol)
                                Text(SpaceSymbols.presets.first { $0.symbol == symbol }?.name ?? symbol)
                                Image(avenSymbol: choosingIcon ? "chevron.up" : "chevron.down", size: 10)
                            }.font(.system(size: 13)).padding(12)
                                .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8))
                        }.buttonStyle(AvenButtonStyle(layout: .row))
                            .accessibilityLabel("Choose Space icon").accessibilityValue(
                                choosingIcon ? "Expanded" : "Collapsed")
                        if choosingIcon { SpaceIconPicker(symbol: $symbol) }
                    }.disabled(busy)
                } else if kind.isCreation {
                    SpaceIconPicker(symbol: $symbol).disabled(busy)
                }
                if kind == .space {
                    Divider()
                    spaceOptions
                    Divider()
                    SpaceCreationVPN(vpn: vpn, settings: $network).disabled(busy)
                }
                if let failure { Text(failure).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
            }
        } footer: {
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Creating private Space") }
                Spacer()
                CreationButton(title: "Cancel") {
                    cancelPendingCreation(); close()
                }.keyboardShortcut(.cancelAction)
                CreationButton(
                    title: creatingPrivateSpace ? "Create Private Space" : "Create", primary: true, action: save
                )
                .keyboardShortcut(.defaultAction).disabled(busy || !valid)
            }
        }
        .onChange(of: privateSpace) {
            failure = nil
            if !privateSpace { secret = ""; confirmation = ""; consent = PortablePasswordConsent() }
        }
        .onDisappear(perform: cancelPendingCreation)
    }

    private var spaceOptions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $privateSpace) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Private Space").font(.system(size: 13, weight: .medium))
                    Text("Protect access and use a dedicated profile.").font(.caption).foregroundStyle(
                        Color.primary.opacity(0.72))
                }
            }.toggleStyle(.switch).controlSize(.small).disabled(busy)
                .accessibilityIdentifier("new-space-private")
            if privateSpace {
                SpaceProtectionFields(
                    method: $method, secret: $secret, confirmation: $confirmation,
                    passwordFallback: $passwordFallback, portable: !access.supportsHardwareBinding,
                    consent: $consent.accepted,
                    supportsHardwareBinding: access.supportsHardwareBinding,
                    supportsDeviceAuthentication: access.supportsDeviceAuthentication, busy: busy, submit: save)
            } else {
                SpaceProfilePicker(
                    profiles: regularProfiles, profileID: $profileID, newProfile: $newProfile, submit: save
                )
                .disabled(busy)
            }
        }
    }

    private func close() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }

    private func save() {
        guard !busy, valid else { return }
        if creatingPrivateSpace {
            let value = method == .password || passwordFallback ? secret : ""
            secret = ""
            confirmation = ""
            failure = nil
            task = Task {
                let accepted = await store.addPrivateSpace(
                    id: privateSpaceID, name: name, method: method, secret: value,
                    portablePassword: consent.accepted && !access.supportsHardwareBinding, symbol: symbol, vpn: network)
                task = nil
                if accepted {
                    close()
                } else {
                    failure = access.failure ?? store.error ?? "The private Space was not created. Please try again."
                }
            }
            return
        }
        let icon = symbol
        switch kind {
        case .space:
            guard
                store.createSpace(
                    name: name, symbol: symbol,
                    profileID: creatingProfile ? nil : profileID, newProfile: creatingProfile ? newProfile : nil,
                    vpn: network)
            else {
                failure =
                    store.error ?? "The Space was not created. Check the profile and VPN connection, then try again."
                return
            }
        case .profile: store.addProfile(name: name, icon: icon.isEmpty ? nil : icon)
        case .assignedProfile: store.addProfile(name: name, icon: icon.isEmpty ? nil : icon, assigningTo: spaceID)
        case .folder: store.addFolder(name: name, inSpace: spaceID)
        case .edit, .icon, .rename, .theme, .protection, .liveFolders, .vpn: return
        }
        close()
    }

    private func cancelPendingCreation() {
        task?.cancel()
        if access.pendingSpace == privateSpaceID { access.cancel() }
    }
}
