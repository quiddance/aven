import AppKit
import AvenKit
import SwiftUI

enum SpaceSheet: String, Identifiable {
    case space, profile, assignedProfile, folder, edit
    var id: String { rawValue }
    var title: String {
        switch self {
        case .space: "New Space"
        case .profile, .assignedProfile: "New Profile"
        case .folder: "New Folder"
        case .edit: "Edit Space"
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
            if NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil {
                Image(systemName: symbol)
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
        Button("Edit Space…") { edit(.edit, space.id) }
        Menu("Set Profile") {
            ForEach(store.workspace.profiles) { profile in
                Toggle(
                    profile.icon.map { "\($0) \(profile.name)" } ?? profile.name,
                    isOn: Binding(
                        get: {
                            store.workspace.spaces.first { $0.id == space.id }?.profileID == profile.id
                        }, set: { if $0 { store.assignProfile(profile.id, toSpace: space.id) } }))
            }
            Divider()
            Button("New Profile…") { edit(.assignedProfile, space.id) }
        }
        Divider()
        Button("New Folder…") { edit(.folder, space.id) }
        Divider()
        Menu("Export “\(space.name)” into Folder") {
            ForEach(store.workspace.spaces.filter { $0.id != space.id }) { target in
                Button(target.name) { store.exportSpace(space.id, toSpace: target.id) }
            }
        }.disabled(store.workspace.spaces.count < 2 || space.tabs.isEmpty)
        Divider()
        Button("Manage Spaces…") { store.spacesManagerPresented = true }
        Divider()
        Button("Delete Space") { remove(space) }.disabled(store.workspace.spaces.count < 2)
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
            Image(systemName: "ellipsis")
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
    @State private var name: String
    @State private var emoji = ""
    @State private var profileID: UUID

    init(kind: SpaceSheet, store: AvenStore, spaceID: UUID) {
        self.kind = kind
        self.store = store
        self.spaceID = spaceID
        let space = store.workspace.spaces.first { $0.id == spaceID } ?? store.space
        _name = State(initialValue: "")
        _profileID = State(initialValue: space.profileID)
    }

    private var validName: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View { creationForm }

    private var creationForm: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(kind.title).font(.title2.weight(.semibold))
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit { save() }
            if kind == .space {
                Picker("Profile", selection: $profileID) {
                    ForEach(store.workspace.profiles) { profile in Text(profile.name).tag(profile.id) }
                }
            }
            if kind == .profile || kind == .assignedProfile {
                EmojiField(value: $emoji)
            }
            if kind == .assignedProfile {
                Text("This space’s tabs will reopen in the new profile, with separate cookies and logins.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            footer
        }.padding(26).frame(width: 350)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Create", action: save)
                .keyboardShortcut(.defaultAction).disabled(!validName)
        }
    }

    private func save() {
        guard validName else { return }
        let icon = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .space: store.addSpace(name: name, profileID: profileID)
        case .profile: store.addProfile(name: name, icon: icon.isEmpty ? nil : icon)
        case .assignedProfile: store.addProfile(name: name, icon: icon.isEmpty ? nil : icon, assigningTo: spaceID)
        case .folder: store.addFolder(name: name, inSpace: spaceID)
        case .edit: return
        }
        dismiss()
    }
}
