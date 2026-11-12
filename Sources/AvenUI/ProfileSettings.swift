import AppKit
import AvenKit
import SwiftUI

private struct ProfileEditRequest: Identifiable {
    let profile: AvenProfile?
    let id = UUID()
}

struct ProfileSettings: View {
    @ObservedObject var store: AvenStore
    @State private var selected: UUID?
    @State private var editor: ProfileEditRequest?
    private var id: UUID {
        if let selected, store.workspace.profiles.contains(where: { $0.id == selected }) {
            return selected
        }
        return store.space.profileID
    }

    private var native: [String: Any] { store.engineProfileSettings[id] ?? [:] }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            profileControls
                .padding(.horizontal, 28)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SettingsGroup("Search") {
                        HStack {
                            Text("Search engine"); Spacer()
                            Picker(
                                "Search engine",
                                selection: Binding(
                                    get: {
                                        native["searchKeyword"] as? String
                                            ?? store.profilePreferences(id).searchEngine.keyword
                                    }, set: { set(["searchKeyword": $0]) })
                            ) {
                                let engines =
                                    native["searchEngines"] as? [[String: String]]
                                    ?? SearchEngine.allCases.map {
                                        ["name": $0.rawValue, "keyword": $0.keyword]
                                    }
                                ForEach(engines, id: \.self) {
                                    Text($0["name"] ?? "Search").tag($0["keyword"] ?? "")
                                }
                            }.labelsHidden().frame(maxWidth: 170, alignment: .trailing)
                        }
                        Divider()
                        HStack {
                            Text("Manage search engines"); Spacer();
                            Button("Search Settings…") { open("chrome://settings/searchEngines") }
                        }
                        Divider()
                        SettingsToggle(
                            "Include search engine suggestions",
                            isOn: Binding(
                                get: {
                                    native["searchSuggestions"] as? Bool
                                        ?? store.profilePreferences(id).suggestions
                                }, set: { set(["searchSuggestions": $0]) }))
                    }.disabled(store.engine == nil)
                    SearchProviderSettings(store: store, profileID: id)
                    SettingsGroup("Tabs and downloads") {
                        HStack {
                            Text("Archive inactive tabs after"); Spacer()
                            Picker(
                                "Auto-Archive",
                                selection: Binding(
                                    get: { store.profilePreferences(id).archiveHours },
                                    set: { value in
                                        store.updateProfilePreferences(id) { $0.archiveHours = value }
                                    })
                            ) {
                                Text("Never").tag(0); Text("12 hours").tag(12); Text("24 hours").tag(24);
                                Text("7 days").tag(168); Text("30 days").tag(720)
                            }.labelsHidden().frame(width: 150, alignment: .trailing)
                        }
                        Text(
                            "Pinned, selected, audible tabs and pages with unsaved-form handlers are kept. Inactive tabs move to Archived Tabs."
                        ).font(.caption).foregroundStyle(.secondary)
                        Divider()
                        HStack {
                            Text("New documents"); Spacer()
                            Picker(
                                "New documents",
                                selection: Binding(
                                    get: { store.profilePreferences(id).newDocument },
                                    set: { value in
                                        store.updateProfilePreferences(id) { $0.newDocument = value }
                                    })
                            ) {
                                Text("Google Docs").tag("https://docs.new");
                                Text("Notion").tag("https://notion.new");
                                Text("Google Sheets").tag("https://sheets.new");
                                Text("Google Slides").tag("https://slides.new")
                            }.labelsHidden().frame(maxWidth: 170, alignment: .trailing)
                        }
                        Divider()
                        HStack {
                            Text("Download location"); Spacer();
                            Button(
                                (native["downloadPath"] as? String).map {
                                    URL(fileURLWithPath: $0).lastPathComponent
                                } ?? "Choose…", action: chooseDownloads)
                        }.disabled(store.engine == nil)
                        SettingsToggle(
                            "Ask where to save each download",
                            isOn: Binding(
                                get: { native["askDownloadLocation"] as? Bool ?? false },
                                set: { set(["askDownloadLocation": $0]) })
                        ).disabled(store.engine == nil)
                    }
                    SettingsGroup("Browsing data") {
                        link("Privacy and Security", "lock.fill", "chrome://settings/privacy")
                        link("Third-Party Cookies", "lock.shield", "chrome://settings/cookies")
                        link("Passwords", "key.fill", "chrome://password-manager/passwords")
                        link("Credit Cards", "creditcard.fill", "chrome://settings/payments")
                        link("Notifications", "bell.fill", "chrome://settings/content/notifications")
                        link("Clear Chromium Browsing Data", "trash", "chrome://settings/clearBrowserData")
                        Button("Clear Aven Archived Tabs…") {
                            let profile = id
                            AvenPrompt(
                                title: "Clear archived tabs for this profile?",
                                message: "This removes closed tabs and their saved navigation from Aven’s archive.",
                                accept: "Clear Archived Tabs", destructive: true
                            ).confirm { store.clearArchivedTabs(for: profile) }
                        }
                        Text("Open tabs and their session history are stored separately.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .settingsPaneInsets()
            }
            .id(id)
        }
        .onChange(of: id, initial: true) { _, profileID in store.refreshProfileSettings(profileID) }
        .sheet(item: $editor) { request in
            ProfileEditor(profile: request.profile) { name, icon in
                if let profile = request.profile {
                    store.editProfile(profile.id, name: name, icon: icon)
                } else {
                    selected = store.createProfile(name, icon: icon)
                }
            }
        }
    }

    private var profileControls: some View {
        SettingsGroup {
            HStack(spacing: 12) {
                Picker("Browsing profile", selection: Binding(get: { id }, set: { selected = $0 })) {
                    ForEach(store.workspace.profiles) { profile in
                        Text([profile.icon, profile.name].compactMap { $0 }.joined(separator: " "))
                            .tag(profile.id)
                    }
                }
                .frame(maxWidth: 260, alignment: .leading)
                Spacer(minLength: 0)
                Menu("Manage Profiles") {
                    Button("New Profile…") { editor = ProfileEditRequest(profile: nil) }
                    Button("Edit Profile…") {
                        if let profile = store.workspace.profiles.first(where: { $0.id == id }) {
                            editor = ProfileEditRequest(profile: profile)
                        }
                    }
                    Divider()
                    Button("Remove Profile…", role: .destructive, action: confirmRemoval)
                        .disabled(store.workspace.profiles.count <= 1)
                }
                .fixedSize()
            }
            Text("Spaces using this profile: \(store.workspace.spaces.filter { $0.profileID == id }.count)")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func confirmRemoval() {
        let profile = id
        AvenPrompt(
            title: "Remove this profile from Aven?",
            message:
                "The profile must have no Spaces, tabs, Glance windows, or archived tabs. Its site data will stay on disk.",
            accept: "Remove Profile", destructive: true
        ).confirm {
            if store.removeProfile(profile) {
                selected = nil
            } else {
                store.error =
                    "Reassign this profile’s Spaces and remove its tabs, archived tabs, and Glance windows first."
            }
        }
    }

    private func set(_ changes: [String: Any]) { store.refreshProfileSettings(id, changes: changes) }
    private func open(_ address: String) { store.openSettingsPage(address, profileID: id) }
    private func chooseDownloads() {
        let profileID = id
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false;
        panel.canCreateDirectories = true; panel.allowsMultipleSelection = false
        panel.begin { response in
            if response == .OK, let url = panel.url {
                store.refreshProfileSettings(profileID, changes: ["downloadPath": url.path])
            }
        }
    }
    private func link(_ title: String, _ symbol: String, _ address: String) -> some View {
        Button {
            open(address)
        } label: {
            HStack {
                Image(systemName: symbol).frame(width: 24).foregroundStyle(.tint); Text(title); Spacer();
                Image(systemName: "arrow.right").foregroundStyle(.tint)
            }.contentShape(Rectangle())
        }.buttonStyle(AvenButtonStyle())
    }
}

private struct ProfileEditor: View {
    let title: String
    let save: (String, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String

    init(profile: AvenProfile?, save: @escaping (String, String?) -> Void) {
        title = profile == nil ? "New Profile" : "Edit Profile"
        self.save = save
        _name = State(initialValue: profile?.name ?? "")
        _emoji = State(initialValue: profile?.icon ?? "")
    }

    private var validName: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.title2.weight(.semibold))
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit(commit)
            EmojiField(value: $emoji)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: commit).keyboardShortcut(.defaultAction).disabled(!validName)
            }
        }.padding(26).frame(width: 350)
    }

    private func commit() {
        guard validName else { return }
        let icon = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        save(name, icon.isEmpty ? nil : icon)
        dismiss()
    }
}

struct TrafficSettings: View {
    @ObservedObject var store: AvenStore
    @Environment(\.dismiss) private var dismiss
    @State private var rules: [TrafficRule] = []
    @State private var fallback = "glance"
    @State private var testURL = ""
    private var invalid: Bool {
        rules.contains { rule in
            rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !store.workspace.spaces.contains(where: { $0.id == rule.spaceID })
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Traffic Control").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Links from other apps follow the first matching rule, from top to bottom.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Text("Routing rules").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    rules.append(TrafficRule(pattern: "", spaceID: store.space.id))
                } label: {
                    Label("Add Rule", systemImage: "plus")
                }
            }
            Group {
                if rules.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.branch").font(.title2).foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        Text("No routing rules").font(.headline)
                        Text("Links use the default destination below.").font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).settingsSurface()
                } else {
                    ScrollView {
                        ruleList
                    }.settingsSurface()
                }
            }.frame(minHeight: 150)
            SettingsGroup {
                HStack {
                    Text("For all other links")
                    Spacer()
                    Picker("Default destination", selection: $fallback) {
                        Text("Glance").tag("glance")
                        Text("Current Space").tag("current")
                        ForEach(store.workspace.spaces) { Text($0.name).tag($0.id.uuidString) }
                    }.frame(width: 220).labelsHidden()
                }
                TextField("Test a URL…", text: $testURL).textFieldStyle(.roundedBorder)
                if let url = URL(string: testURL), ["http", "https"].contains(url.scheme ?? "") {
                    let destination = rules.first { $0.matches(url) }.flatMap { rule in
                        store.workspace.spaces.first { $0.id == rule.spaceID }?.name
                    }
                    let fallbackName =
                        fallback == "glance"
                        ? "Glance"
                        : store.workspace.spaces.first { $0.id.uuidString == fallback }?.name ?? "Current Space"
                    Text("Opens in \(destination ?? fallbackName)").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    store.updatePreferences {
                        $0.trafficRules = rules
                        $0.externalLinksInGlance = fallback == "glance"
                        $0.defaultLinkSpaceID = UUID(uuidString: fallback)
                    }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(invalid)
            }
        }
        .padding(24)
        .frame(width: 760, height: 530)
        .background { SettingsBackdrop(themeColor: store.space.themeColor).ignoresSafeArea() }
        .onAppear {
            rules = store.preferences.trafficRules.filter { rule in
                store.workspace.spaces.contains { $0.id == rule.spaceID }
            }
            fallback =
                store.preferences.defaultLinkSpaceID?.uuidString
                ?? (store.preferences.externalLinksInGlance ? "glance" : "current")
        }
    }

    private var ruleList: some View {
        VStack(spacing: 8) {
            ForEach($rules) { $rule in
                HStack(spacing: 8) {
                    Toggle("Enabled", isOn: $rule.enabled).labelsHidden().toggleStyle(.checkbox)
                    Picker("Match", selection: $rule.match) {
                        ForEach(TrafficMatch.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 135)
                    TextField(rule.match == .host ? "example.com" : "URL text", text: $rule.pattern)
                        .textFieldStyle(.roundedBorder)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Picker("Space", selection: $rule.spaceID) {
                        ForEach(store.workspace.spaces) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 145)
                    VStack(spacing: 0) {
                        Button {
                            move(rule.id, -1)
                        } label: {
                            Image(systemName: "arrow.up")
                        }.accessibilityLabel("Move Rule Up")
                        Button {
                            move(rule.id, 1)
                        } label: {
                            Image(systemName: "arrow.down")
                        }.accessibilityLabel("Move Rule Down")
                    }.buttonStyle(AvenButtonStyle(layout: .icon(20))).font(.system(size: 10))
                    Button {
                        rules.removeAll { $0.id == rule.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }.buttonStyle(AvenButtonStyle(layout: .icon(24))).help("Remove Rule").accessibilityLabel(
                        "Remove Rule")
                }.padding(8).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
        }.padding(8)
    }
    private func move(_ id: UUID, _ offset: Int) {
        if let index = rules.firstIndex(where: { $0.id == id }), rules.indices.contains(index + offset) {
            rules.swapAt(index, index + offset)
        }
    }
}
