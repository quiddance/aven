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
    private var id: UUID { store.presentationWorkspace.settingsProfile(selected, fallback: store.space.profileID) }

    private var native: [String: Any] { store.engineProfileSettings[id] ?? [:] }

    @ViewBuilder
    private var searchEngineChoices: some View {
        let engines = SearchEngine.profileChoices(in: native)
        if let current = native["searchKeyword"] as? String,
            !engines.contains(where: { $0["keyword"] == current })
        {
            Text(native["searchName"] as? String ?? current).tag(current).disabled(true)
        }
        ForEach(engines, id: \.self) {
            Text($0["name"] ?? "Search").tag($0["keyword"] ?? "")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            profileControls
                .padding(.horizontal, 28)
            if !store.isProfileAccessible(id) {
                PrivateProfileSettingsLock(store: store, profileID: id)
            } else {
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
                                searchEngineChoices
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
                        StreamingSettings(store: store, profiles: store.localProfiles, profile: id).id(id)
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
                            link("Password Manager", "key.fill", "chrome://password-manager/passwords")
                            link("More Payment Methods", "creditcard.fill", "chrome://settings/payments")
                        link("Notifications", "bell.fill", "chrome://settings/content/notifications")
                            link("Clear Other Browsing Data", "trash", "chrome://settings/clearBrowserData")
                            ClearProfileHistory(store: store, profile: id)
                            Button("Clear Archived Tabs…") {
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
        }
        .onChange(of: store.isProfileAccessible(id)) { _, accessible in if !accessible { editor = nil } }
        .onChange(of: id, initial: true) { _, profileID in store.refreshProfileSettings(profileID) }
        .avenCreationSheet(item: $editor, height: 540) { request, dismiss in
            ProfileEditor(profile: request.profile, dismiss: dismiss) { name, icon in
                if let profile = request.profile {
                    guard store.isProfileAccessible(profile.id) else { return false }
                    store.editProfile(profile.id, name: name, icon: icon)
                    return true
                } else {
                    guard let id = store.createProfile(name, icon: icon) else { return false }
                    selected = id
                    return true
                }
            }
        }
    }

    private var profileControls: some View {
        SettingsGroup {
            HStack(spacing: 12) {
                Picker("Browsing profile", selection: Binding(get: { id }, set: { selected = $0 })) {
                    ForEach(store.presentationWorkspace.profiles) { profile in
                        Label {
                            Text(profile.name)
                        } icon: {
                            SpaceIcon(symbol: profile.icon ?? "person.crop.circle.fill")
                        }
                            .tag(profile.id)
                    }
                }
                .frame(maxWidth: 260, alignment: .leading)
                Spacer(minLength: 0)
                Menu("Manage Profiles") {
                    Button("New Profile…") { editor = ProfileEditRequest(profile: nil) }
                    Button("Edit Profile…") {
                        if let profile = store.presentationWorkspace.profiles.first(where: { $0.id == id }) {
                            editor = ProfileEditRequest(profile: profile)
                        }
                    }
                    Divider()
                    Button("Remove Profile…", role: .destructive, action: confirmRemoval)
                        .disabled(store.presentationWorkspace.profiles.count <= 1)
                }
                .fixedSize()
            }
            Text("Spaces using this profile: \(store.presentationWorkspace.spaces.filter { $0.profileID == id }.count)")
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
                Image(avenSymbol: symbol).frame(width: 24).foregroundStyle(.tint); Text(title); Spacer();
                Image(avenSymbol: "arrow.right").foregroundStyle(.tint)
            }.contentShape(Rectangle())
        }.buttonStyle(AvenButtonStyle())
    }
}

struct TrafficSettings: View {
    @ObservedObject var store: AvenStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = TrafficRulesDraft()
    private var locked: Set<UUID> {
        Set(store.workspace.spaces.filter { store.isSpaceLocked($0.id) }.map(\.id))
    }
    private var destinations: [AvenSpace] { store.presentationWorkspace.spaces.filter { !store.isSpaceLocked($0.id) } }

    var body: some View {
        let current = draft.refreshed(in: store.workspace, locked: locked)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Traffic Control").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Links from other apps follow the first matching rule, from top to bottom.")
                    .foregroundStyle(.secondary)
            }
            if let reason = current.unavailable {
                Text(reason).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("Routing rules").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button {
                        draft.rules.append(TrafficRule(pattern: "", spaceID: store.space.id))
                    } label: {
                        Label("Add Rule", avenSymbol: "plus")
                    }.disabled(store.isSpaceLocked(store.space.id))
                }
                Group {
                    if draft.rules.isEmpty {
                        VStack(spacing: 6) {
                            Image(avenSymbol: "arrow.triangle.branch", size: 22).foregroundStyle(.tint)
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
                        Picker("Default destination", selection: $draft.fallback) {
                            Text("Glance").tag("glance")
                            Text("Current Space").tag("current")
                            ForEach(destinations) { Text($0.name).tag($0.id.uuidString) }
                        }.frame(width: 220).labelsHidden()
                    }
                    TextField("Test a URL…", text: $draft.testURL).textFieldStyle(.roundedBorder)
                    if let destination = draft.preview(in: store.presentationWorkspace) {
                        Text("Opens in \(destination)").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    guard let updated = draft.applying(in: store.workspace, locked: locked) else { return }
                    store.updatePreferences { $0 = updated }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(!current.isValid(in: store.workspace))
            }
        }
        .padding(24)
        .frame(width: 760, height: 530)
        .background { SettingsBackdrop(themeColor: store.space.themeColor).ignoresSafeArea() }
        .onAppear { draft = TrafficRulesDraft(workspace: store.workspace, locked: locked) }
        .onChange(of: current.unavailable) { _, reason in
            if reason != nil { draft = current }
        }
    }

    private var ruleList: some View {
        VStack(spacing: 8) {
            ForEach($draft.rules) { $rule in
                HStack(spacing: 8) {
                    Toggle("Enabled", isOn: $rule.enabled).labelsHidden().toggleStyle(.checkbox)
                    Picker("Match", selection: $rule.match) {
                        ForEach(TrafficMatch.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 135)
                    TextField(rule.match == .host ? "example.com" : "URL text", text: $rule.pattern)
                        .textFieldStyle(.roundedBorder)
                    Image(avenSymbol: "arrow.right").foregroundStyle(.secondary)
                    Picker("Space", selection: $rule.spaceID) {
                        ForEach(destinations) { Text($0.name).tag($0.id) }
                    }.labelsHidden().frame(width: 145)
                    VStack(spacing: 0) {
                        Button {
                            draft.move(rule.id, by: -1)
                        } label: {
                            Image(avenSymbol: "arrow.up")
                        }.accessibilityLabel("Move Rule Up")
                        Button {
                            draft.move(rule.id, by: 1)
                        } label: {
                            Image(avenSymbol: "arrow.down")
                        }.accessibilityLabel("Move Rule Down")
                    }.buttonStyle(AvenButtonStyle(layout: .icon(20))).font(.system(size: 10))
                    Button {
                        draft.rules.removeAll { $0.id == rule.id }
                    } label: {
                        Image(avenSymbol: "minus.circle")
                    }.buttonStyle(AvenButtonStyle(layout: .icon(24))).help("Remove Rule").accessibilityLabel(
                        "Remove Rule")
                }.padding(8).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            }
        }.padding(8)
    }

}
