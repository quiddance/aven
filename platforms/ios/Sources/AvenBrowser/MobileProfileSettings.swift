#if os(iOS)
    import AvenCore
    import SwiftUI

    struct MobileProfileSettings: View {
        @ObservedObject var store: WebKitWorkspace
        @State private var selected: UUID?
        @State private var editor: Editor?
        @State private var profileActions = false
        @State private var pending: Pending?
        @State private var problem: String?

        init(store: WebKitWorkspace, profileID: UUID?) {
            self.store = store
            _selected = State(initialValue: profileID)
        }

        private enum Editor: Identifiable {
            case profile(AvenProfile?), provider(UUID, SearchProvider?)
            var id: String {
                switch self {
                case .profile(let profile): "profile-\(profile?.id.uuidString ?? "new")"
                case .provider(let profile, let provider): "\(profile.uuidString)-\(provider?.id.uuidString ?? "new")"
                }
            }
        }

        private enum Pending: Identifiable {
            case removeProfile(AvenProfile), removeProvider(UUID, SearchProvider), clearArchive(AvenProfile)

            var id: UUID {
                switch self {
                case .removeProfile(let profile), .clearArchive(let profile): profile.id
                case .removeProvider(_, let provider): provider.id
                }
            }
            var title: String {
                switch self {
                case .removeProfile(let profile): "Remove “\(profile.name)” from Aven?"
                case .removeProvider(_, let provider): "Remove “\(provider.name)”?"
                case .clearArchive(let profile): "Clear Archived Tabs for “\(profile.name)”?"
                }
            }
            var message: String {
                switch self {
                case .removeProfile:
                    "Only unused profiles can be removed. Website data, browsing history and downloaded files stay on this device."
                case .removeProvider:
                    "Its saved search address will be removed from this profile’s command bar."
                case .clearArchive:
                    "This removes the profile’s archived tabs. Open tabs and browsing history are kept."
                }
            }
            var action: String {
                switch self {
                case .removeProfile: "Remove Profile"
                case .removeProvider: "Remove Provider"
                case .clearArchive: "Clear Archived Tabs"
                }
            }
        }

        private var profileID: UUID { store.workspace.settingsProfile(selected, fallback: store.space.profileID) }

        var body: some View {
            Form {
                if let profile = store.workspace.profiles.first(where: { $0.id == profileID }), !store.isPrivate {
                    profileSelection(profile)
                    search(profile.id)
                    searchProviders(profile.id)
                    tabDefaults(profile.id)
                    browsingData(profile)
                }
            }
            .navigationTitle(SettingsSection.profiles.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $editor) { edit in
                switch edit {
                case .profile(let profile):
                    MobileProfileEditor(profile: profile) { name, icon in
                        selected = try store.saveProfile(profile?.id, name: name, icon: icon)
                    }
                case .provider(let id, let provider):
                    MobileSearchProviderEditor(provider: provider, preferences: store.profilePreferences(id)) {
                        name, address in
                        try store.saveSearchProvider(provider?.id, name: name, address: address, profile: id)
                    }
                }
            }
            .alert(
                pending?.title ?? "Confirm Change",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                presenting: pending
            ) { change in
                Button(change.action, role: .destructive) { perform(change) }
                Button("Cancel", role: .cancel) { pending = nil }
            } message: { change in
                if case .clearArchive(let profile) = change, store.hasRetainedGlances(profile: profile.id) {
                    Text(
                        "This removes the profile’s archived tabs. Live archived Glances will close, and unsaved changes may be lost. Open tabs and browsing history are kept."
                    )
                } else {
                    Text(change.message)
                }
            }
            .modifier(MobileSettingsErrorAlert(problem: $problem))
        }

        private func profileSelection(_ profile: AvenProfile) -> some View {
            Section {
                Picker("Browsing Profile", selection: Binding(get: { profileID }, set: { selected = $0 })) {
                    ForEach(store.workspace.profiles) { candidate in
                        Text([candidate.icon, candidate.name].compactMap { $0 }.joined(separator: " ")).tag(
                            candidate.id)
                    }
                }
                .accessibilityIdentifier("settings-browsing-profile")
                Button("Manage Profiles") { profileActions = true }
                    .accessibilityIdentifier("settings-manage-profiles")
                    .confirmationDialog("Manage Profiles", isPresented: $profileActions, titleVisibility: .visible) {
                        Button("New Profile") { editor = .profile(nil) }
                        Button("Edit Profile") { editor = .profile(profile) }
                        if store.workspace.profiles.count > 1 {
                            Button("Remove Profile…", role: .destructive) {
                                Task { @MainActor in
                                    await Task.yield()
                                    pending = .removeProfile(profile)
                                }
                            }
                        }
                        Button("Cancel", role: .cancel) {}
                    }
            } footer: {
                Text("Spaces using this profile: \(store.workspace.spaces.filter { $0.profileID == profile.id }.count)")
            }
        }

        private func search(_ id: UUID) -> some View {
            Section {
                Picker("Search Engine", selection: preference(\.searchEngine, profile: id)) {
                    ForEach(SearchEngine.allCases) { engine in Text(engine.displayName).tag(engine) }
                }
                .accessibilityIdentifier("settings-search-engine")
                Toggle("Search Suggestions", isOn: preference(\.suggestions, profile: id))
                    .accessibilityIdentifier("settings-search-suggestions")
            } header: {
                Text("Search")
            } footer: {
                Text("When enabled, Aven sends eligible address bar searches to your search engine as you type.")
            }
        }

        private func searchProviders(_ id: UUID) -> some View {
            Section {
                ForEach(store.profilePreferences(id).searchProviders) { provider in
                    Button {
                        editor = .provider(id, provider)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(provider.name)
                            Text(verbatim: provider.queryURL).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .accessibilityIdentifier("settings-search-provider")
                    .swipeActions {
                        Button("Remove", role: .destructive) { pending = .removeProvider(id, provider) }
                    }
                    .contextMenu {
                        Button("Remove Provider", role: .destructive) { pending = .removeProvider(id, provider) }
                    }
                }
                Button("Add Provider", systemImage: "plus") { editor = .provider(id, nil) }
            } header: {
                Text("Command Bar Search Providers")
            } footer: {
                Text("Type a provider’s name in the command bar and choose it to search with that provider.")
            }
        }

        private func tabDefaults(_ id: UUID) -> some View {
            Section {
                Picker("Archive inactive tabs after", selection: preference(\.archiveHours, profile: id)) {
                    Text("Never").tag(0)
                    Text("12 hours").tag(12)
                    Text("24 hours").tag(24)
                    Text("7 days").tag(168)
                    Text("30 days").tag(720)
                }
                .accessibilityIdentifier("settings-archive-hours")
                Picker("New Documents", selection: preference(\.newDocument, profile: id)) {
                    ForEach(NewDocumentProvider.allCases, id: \.self) { provider in
                        Text(provider.rawValue).tag(provider.address)
                    }
                    let current = store.profilePreferences(id).newDocument
                    if !NewDocumentProvider.allCases.contains(where: { $0.address == current }) {
                        Text(URL(string: current)?.host ?? "Custom").tag(current)
                    }
                }
                .accessibilityIdentifier("settings-new-document")
            } header: {
                Text("Tabs")
            } footer: {
                Text(
                    "Aven only auto-archives unloaded tabs on iPhone and iPad. Pins, selected tabs and split panes stay open."
                )
            }
        }

        private func browsingData(_ profile: AvenProfile) -> some View {
            Section("Browsing Data") {
                Button("Clear Archived Tabs…", role: .destructive) { pending = .clearArchive(profile) }
                    .disabled(!(store.workspace.archivedTabs ?? []).contains { $0.profileID == profile.id })
            }
        }

        private func preference<Value>(_ key: WritableKeyPath<ProfilePreferences, Value>, profile: UUID) -> Binding<
            Value
        > {
            Binding(
                get: { store.profilePreferences(profile)[keyPath: key] },
                set: { value in
                    do { try store.updateProfilePreferences(profile) { $0[keyPath: key] = value } } catch {
                        problem = error.localizedDescription
                    }
                })
        }

        private func perform(_ change: Pending) {
            pending = nil
            do {
                switch change {
                case .removeProfile(let profile):
                    try store.removeProfile(profile.id)
                    selected = nil
                case .removeProvider(let profile, let provider):
                    try store.updateProfilePreferences(profile) {
                        $0.searchProviders.removeAll { $0.id == provider.id }
                    }
                case .clearArchive(let profile):
                    try store.clearArchivedTabs(profile: profile.id)
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
#endif
