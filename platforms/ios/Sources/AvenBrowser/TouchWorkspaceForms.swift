#if os(iOS)
    import AvenCore
    import SwiftUI

    struct TouchWorkspaceForm: View {
        enum Request {
            case space, profile(UUID?), folder(UUID, AvenFolder?), group(UUID, UUID), tab(AvenTab), pinnedURL(AvenTab)

            var title: String {
                switch self {
                case .space: "New Space"
                case .profile: "New Profile"
                case .folder(_, nil), .group: "New Folder"
                case .folder: "Edit Folder"
                case .tab: "Rename Tab"
                case .pinnedURL: "Edit Pinned Page"
                }
            }

            var isEditing: Bool {
                switch self {
                case .folder(_, .some), .tab, .pinnedURL: true
                default: false
                }
            }

            var isCreatingFolder: Bool {
                if case .folder(_, nil) = self { return true }
                return false
            }
        }

        @ObservedObject var store: WebKitWorkspace
        let request: Request
        let dismiss: () -> Void
        @State private var name = ""
        @State private var emoji = ""
        @State private var profileID: UUID?
        @State private var invalidAddress = false
        @FocusState private var focused: Bool

        var body: some View {
            NavigationStack {
                Form {
                    Section {
                        if case .pinnedURL = request {
                            TextField("Pinned URL", text: $name)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($focused)
                                .accessibilityIdentifier("pinned-url")
                                .onChange(of: name) { _, _ in invalidAddress = false }
                                .onSubmit { if !BrowserEditorInput.name(name).isEmpty { save() } }
                            if invalidAddress {
                                Text("Enter an HTTP or HTTPS address, or about:blank.")
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            TextField("Name", text: $name)
                                .focused($focused)
                                .accessibilityIdentifier("workspace-name")
                                .onSubmit {
                                    if request.isCreatingFolder && !BrowserEditorInput.name(name).isEmpty { save() }
                                }
                        }
                    }
                    switch request {
                    case .space:
                        Picker("Profile", selection: $profileID) {
                            ForEach(store.workspace.profiles) { profile in Text(profile.name).tag(Optional(profile.id))
                            }
                        }
                    case .profile(let spaceID):
                        TextField("Profile Emoji (optional)", text: $emoji)
                            .onChange(of: emoji) { _, value in if value.count > 1 { emoji = String(value.suffix(1)) } }
                        if spaceID != nil {
                            Text("Open tabs using this Space’s profile will reopen with the new profile.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    case .folder(_, .some):
                        TextField("Folder Emoji", text: $emoji)
                            .onChange(of: emoji) { _, value in if value.count > 1 { emoji = String(value.suffix(1)) } }
                    default: EmptyView()
                    }
                }
                .navigationTitle(request.title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: dismiss)
                            .keyboardShortcut(
                                request.isCreatingFolder && store.workspaceChangeNotice == nil ? .cancelAction : nil)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(request.isEditing ? "Save" : "Create", action: save)
                            .disabled(BrowserEditorInput.name(name).isEmpty)
                    }
                }
                .task {
                    switch request {
                    case .space: profileID = store.space.profileID
                    case .folder(_, let folder):
                        name = folder?.name ?? ""
                        emoji = folder?.icon ?? ""
                    case .tab(let tab): name = tab.displayTitle
                    case .pinnedURL(let tab): name = (tab.pinnedURL ?? tab.url).absoluteString
                    case .profile, .group: break
                    }
                    focused = true
                }
            }
        }

        private func save() {
            switch request {
            case .space:
                store.addSpace(name, profile: profileID ?? store.space.profileID)
            case .profile(let spaceID):
                store.addProfile(name, icon: emoji.isEmpty ? nil : emoji, assignedTo: spaceID)
            case .folder(let spaceID, let folder):
                if let folder {
                    guard store.editFolder(folder.id, name: name, icon: emoji.isEmpty ? "📁" : emoji, in: spaceID)
                    else { return }
                } else {
                    guard store.addFolder(name, in: spaceID) else { return }
                }
            case .group(let moving, let pin):
                store.groupTabs(moving, with: pin, name: name, finish: dismiss)
                return
            case .tab(let tab):
                store.renameTab(tab.id, to: name)
            case .pinnedURL(let tab):
                guard WebKitWorkspace.pinnedAddress(name) != nil else {
                    invalidAddress = true
                    return
                }
                guard store.editPinnedURL(tab.id, address: name) else { return }
            }
            dismiss()
        }
    }

    struct TouchFolderSearch: View {
        let folder: AvenFolder
        let tabs: [AvenTab]
        let select: (UUID) -> Void
        let dismiss: () -> Void
        @State private var query = ""
        @FocusState private var focused: Bool

        private var matches: [AvenTab] {
            tabs.filter {
                query.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(query)
                    || $0.url.absoluteString.localizedCaseInsensitiveContains(query)
            }
        }

        var body: some View {
            NavigationStack {
                List {
                    Section {
                        TextField("Search \(folder.name)", text: $query).focused($focused)
                            .onSubmit { if let first = matches.first { select(first.id) } }
                    }
                    if matches.isEmpty {
                        Text(query.isEmpty ? "This folder is empty" : "No matching tabs").foregroundStyle(.secondary)
                    }
                    ForEach(matches) { tab in
                        Button {
                            select(tab.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tab.displayTitle).lineLimit(1)
                                if let visited = tab.lastVisitedAt {
                                    Text(visited, format: .relative(presentation: .named))
                                        .font(.caption).foregroundStyle(.secondary)
                                } else if let host = tab.url.host {
                                    Text(host).font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(minHeight: 44)
                        }
                    }
                }
                .navigationTitle(folder.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done", action: dismiss) }
                .task { focused = true }
            }
        }
    }

    struct WorkspaceChangeAlert: ViewModifier {
        @ObservedObject var store: WebKitWorkspace
        let enabled: Bool

        func body(content: Content) -> some View {
            let change = enabled ? store.pendingWorkspaceChange : nil
            let notice = enabled ? store.workspaceChangeNotice : nil
            content.alert(
                change?.title ?? notice?.title ?? "",
                isPresented: Binding(
                    get: { change != nil || notice != nil },
                    set: { presented in
                        guard enabled, !presented else { return }
                        if let change { store.resolveWorkspaceConfirmation(change.id, approve: false) }
                        if notice != nil { store.workspaceChangeNotice = nil }
                    })
            ) {
                if let change {
                    Button("Cancel", role: .cancel) {
                        store.resolveWorkspaceConfirmation(change.id, approve: false)
                    }
                    Button(change.action, role: change.destructive ? .destructive : nil) {
                        store.resolveWorkspaceConfirmation(change.id, approve: true)
                    }
                } else {
                    Button("OK") { store.workspaceChangeNotice = nil }
                }
            } message: {
                if let message = change?.message ?? notice?.message { Text(message) }
            }
        }
    }
#endif
