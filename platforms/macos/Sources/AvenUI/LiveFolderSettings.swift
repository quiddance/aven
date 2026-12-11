import AvenCore
import AvenKit
import SwiftUI

struct LiveFolderSettings: View {
    @ObservedObject var store: AvenStore
    @ObservedObject private var connections: LiveFolders
    @State private var spaceID: UUID
    @State private var editing: LiveFolderService?

    init(store: AvenStore, spaceID: UUID? = nil) {
        self.store = store
        connections = store.liveFolders
        _spaceID = State(initialValue: spaceID ?? store.space.id)
    }

    private var space: AvenSpace? { store.presentationWorkspace.spaces.first { $0.id == spaceID } }
    private var profileID: UUID { space?.profileID ?? store.space.profileID }
    private var updates: LiveFolderPreferences { store.liveFolderPreferences(profileID) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Picker("Space", selection: $spaceID) {
                    ForEach(store.presentationWorkspace.spaces) { Text($0.name).tag($0.id) }
                }
                GroupBox("Profile updates") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(
                            "Add folders for signed-in services I use",
                            isOn: Binding(
                                get: { updates.automaticConnections != false },
                                set: { value in
                                    var settings = updates; settings.automaticConnections = value
                                    store.updateProfilePreferences(profileID) { $0.liveFolders = settings }
                                    connections.refreshDue()
                                }))
                        Toggle(
                            "Refresh automatically",
                            isOn: Binding(
                                get: { updates.automaticRefresh },
                                set: { value in
                                    var settings = updates
                                    settings.automaticRefresh = value
                                    store.updateProfilePreferences(profileID) { $0.liveFolders = settings }
                                    connections.refreshDue()
                                }))
                        Picker(
                            "Refresh every",
                            selection: Binding(
                                get: { updates.refreshMinutes },
                                set: { value in
                                    var settings = updates
                                    settings.refreshMinutes = value
                                    store.updateProfilePreferences(profileID) { $0.liveFolders = settings }
                                })
                        ) {
                            ForEach([1, 5, 15, 30], id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                        }.disabled(!updates.automaticRefresh)
                        Text(
                            "Updates and connections belong to this Space’s profile and apply in every Space using it. Pausing updates keeps folders and pins."
                        )
                        .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                    }.padding(8)
                }.disabled(store.isSpaceLocked(spaceID))
                if store.isSpaceLocked(spaceID) {
                    Text("Unlock this Space to manage its connections.").foregroundStyle(Color.primary.opacity(0.75))
                } else if let space {
                    Text(
                        "Connections use the \(store.presentationWorkspace.profiles.first { $0.id == space.profileID }?.name ?? "current") profile."
                    )
                    .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                    VStack(spacing: 0) {
                        ForEach(LiveFolderService.allCases) { service in
                            let folder = space.folders.first { $0.live?.service == service }
                            let available = store.availableLiveFolders(inSpace: spaceID).filter {
                                $0.service == service
                            }
                            HStack(spacing: 12) {
                                Image(avenSymbol: "bolt.fill").foregroundStyle(Color.primary.opacity(0.75))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(service.rawValue).fontWeight(.medium)
                                    Text(
                                        folder.map { status($0) }
                                            ?? (available.isEmpty ? "Not connected" : "Available for this profile")
                                    )
                                    .font(.callout).foregroundStyle(Color.primary.opacity(0.75)).lineLimit(2)
                                }
                                Spacer()
                                if let folder {
                                    Button("Refresh") { connections.refresh(folder.id, force: true) }
                                        .disabled(connections.statuses[folder.id]?.refreshing == true)
                                }
                                if folder == nil, !available.isEmpty {
                                    Menu("Add to Space") {
                                        ForEach(Array(available.enumerated()), id: \.element.connectionID) {
                                            index, source in
                                            Button(source.site?.host ?? "\(service.rawValue) connection \(index + 1)") {
                                                store.showLiveFolder(source, inSpace: spaceID)
                                            }
                                        }
                                    }
                                }
                                Button(
                                    folder == nil ? (available.isEmpty ? "Connect…" : "New Connection…") : "Settings…"
                                ) { editing = service }
                                .accessibilityLabel(
                                    "\(service.rawValue) \(folder == nil ? "connection" : "settings")")
                            }.padding(.vertical, 12)
                            if service != LiveFolderService.allCases.last { Divider() }
                        }
                    }
                    Text(
                        "Live folders keep their names and stay in your sidebar. You can reorder their pins and keep a separate regular pin for anything you want to retain."
                    )
                    .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                }
            }.settingsPaneInsets()
        }.sheet(item: $editing) { service in
            LiveFolderConnectionEditor(store: store, spaceID: spaceID, service: service)
        }
    }

    private func status(_ folder: AvenFolder) -> String {
        if connections.statuses[folder.id]?.refreshing == true { return "Refreshing…" }
        if let error = connections.statuses[folder.id]?.error { return error }
        if folder.live?.paused == true { return "Updates paused" }
        if !updates.automaticRefresh { return "Automatic updates paused" }
        return "Connected"
    }
}

struct LiveFolderConnectionEditor: View {
    @ObservedObject var store: AvenStore
    let spaceID: UUID
    let service: LiveFolderService
    @State private var profileID: UUID
    @State private var source: LiveFolderSource
    @State private var useWebsite: Bool
    @State private var site: String
    @State private var feeds: String
    @State private var secret = ""
    @State private var user = ""
    @State private var busy = false
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var initialFocus: Bool

    init(store: AvenStore, spaceID: UUID, service: LiveFolderService) {
        self.store = store
        self.spaceID = spaceID
        self.service = service
        _profileID = State(
            initialValue: store.presentationWorkspace.spaces.first { $0.id == spaceID }?.profileID
                ?? store.space.profileID)
        let saved = store.presentationWorkspace.spaces.first { $0.id == spaceID }?.folders.first {
            $0.live?.service == service
        }?.live
        _source = State(initialValue: saved ?? LiveFolderSource(service: service))
        _useWebsite = State(initialValue: saved?.sessionURL != nil || saved == nil)
        _site = State(
            initialValue: saved?.sessionURL?.absoluteString ?? saved?.site?.absoluteString
                ?? store.suggestedLiveFolderSessionURL(service, inSpace: spaceID)?.absoluteString ?? "")
        _feeds = State(initialValue: saved?.feeds.map(\.absoluteString).joined(separator: "\n") ?? "")
    }

    private var folder: AvenFolder? {
        store.presentationWorkspace.spaces.first { $0.id == spaceID }?.folders.first { $0.live?.service == service }
    }
    private var available: Bool {
        !store.isSpaceLocked(spaceID)
            && store.presentationWorkspace.spaces.first { $0.id == spaceID }?.profileID == profileID
    }
    private var privateSpace: Bool {
        store.presentationWorkspace.spaces.first { $0.id == spaceID }?.protection != nil
    }
    private var configuration: LiveFolderSource {
        var value = source
        value.sessionURL =
            useWebsite && service != .feeds
            ? URL(string: site.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                LiveFolderWebsiteQuery.accountURL($0, service: service)
            } : nil
        value.site =
            [.gitlab, .jira].contains(service) ? URL(string: site.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
        if service == .gitlab, source.site == nil,
            value.site?.absoluteString == "https://gitlab.com" || value.site?.absoluteString == "https://gitlab.com/"
        {
            value.site = nil
        }
        if useWebsite, let address = value.sessionURL, [.gitlab, .jira].contains(service),
            var origin = URLComponents(url: address, resolvingAgainstBaseURL: false)
        {
            origin.path = ""; origin.query = nil; origin.fragment = nil; value.site = origin.url
        }
        value.feeds =
            service == .feeds
            ? feeds.split(whereSeparator: \.isNewline).compactMap {
                URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines))
            } : []
        return value
    }
    private var valid: Bool {
        guard configuration.isValid,
            service == .feeds || (useWebsite && !LiveFolderWebsiteQuery.queries(for: configuration).isEmpty)
                || (folder != nil && folder?.live?.site == configuration.site && folder?.live?.sessionURL == nil)
                || !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            service != .feeds || configuration.feeds.count == feeds.split(whereSeparator: \.isNewline).count
        else { return false }
        if !useWebsite, service == .jira, configuration.site?.host?.hasSuffix(".atlassian.net") == true, !secret.isEmpty
        {
            return !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(service.rawValue).font(.title2.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if service == .feeds {
                        Text("Paste RSS or Atom feed addresses, one per line.").foregroundStyle(
                            Color.primary.opacity(0.75))
                        TextEditor(text: $feeds).font(.body).frame(height: 100).focused($initialFocus)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.3)))
                            .accessibilityLabel("Feed addresses")
                    } else {
                        Toggle("Use signed-in website", isOn: $useWebsite)
                            .onChange(of: useWebsite) {
                                secret = ""; user = ""
                            }
                        if useWebsite {
                            TextField("Account or workspace page", text: $site).textFieldStyle(.roundedBorder).focused(
                                $initialFocus)
                            Text(
                                "Uses your sign-in in this profile. Use your workspace address for Linear or Jira. If the website’s account view isn’t available, turn this off to use an access token."
                            )
                            .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                            Text(
                                service == .github && source.activityPeriod != .allTime
                                    ? "Website updates use the recent items the page exposes. Use an access token for complete list updates."
                                    : "Website updates use the items the page exposes. Unseen cached pins are kept until the site confirms they’re closed. Use an access token for complete list updates."
                            )
                            .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                        } else {
                            if [.gitlab, .jira].contains(service) {
                                TextField(service == .jira ? "Jira site URL" : "GitLab site URL", text: $site)
                                    .textFieldStyle(.roundedBorder)
                            }
                            if service == .jira {
                                TextField("Account email for Jira Cloud", text: $user).textFieldStyle(.roundedBorder)
                                Text("For Jira Data Center, leave email empty and use a personal access token.")
                                    .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                            }
                            SecureField("Access token", text: $secret).textFieldStyle(.roundedBorder).focused(
                                $initialFocus)
                            if let folder, folder.live?.site != configuration.site {
                                Text("Enter an access token for the new server.").font(.callout)
                                    .foregroundStyle(Color.primary.opacity(0.75))
                            }
                            Text(
                                folder == nil
                                    ? (privateSpace
                                        ? "Use a token with read access. It stays inside this Space’s encrypted profile."
                                        : "Use a token with read access. It is stored in this Mac’s Keychain.")
                                    : "Leave the token blank to keep this profile’s saved connection."
                            )
                            .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                            Link("How to create an access token", destination: tokenHelp)
                        }
                        Divider()
                        if service == .github {
                            Picker(
                                "Last updated",
                                selection: Binding(
                                    get: { source.activityPeriod ?? .month },
                                    set: { source.activityPeriod = $0 }
                                )
                            ) {
                                ForEach(LiveFolderActivityPeriod.allCases) { Text($0.title).tag($0) }
                            }
                            Text(
                                "Only matching work updated in this period appears. Open pages stay available if they leave the folder."
                            )
                            .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                        }
                        if [.github, .gitlab].contains(service) {
                            Toggle(
                                service == .github ? "Pull requests" : "Merge requests",
                                isOn: $source.includePullRequests)
                            Toggle("Issues", isOn: $source.includeIssues)
                        }
                        Toggle("Assigned to me", isOn: $source.includeAssigned)
                        Toggle(service == .jira ? "Reported by me" : "Created by me", isOn: $source.includeAuthored)
                        if [.github, .gitlab].contains(service) {
                            Toggle("Mentions", isOn: $source.includeMentions)
                            Toggle("Review requests", isOn: $source.includeReviews).disabled(
                                !source.includePullRequests)
                        }
                    }
                    Divider()
                    Toggle("Pause this integration’s updates", isOn: $source.paused)
                    if let folder, folder.live?.dismissedItems.isEmpty == false {
                        Button("Restore dismissed items") {
                            store.liveFolders.restoreDismissed(folder.id); dismiss()
                        }
                    }
                    if let folder, service != .feeds, !useWebsite {
                        Button("Disconnect Account") {
                            busy = true
                            task = Task {
                                do { try await store.liveFolders.disconnect(folder.id); dismiss() } catch {
                                    self.error = "Couldn’t disconnect this account. Please try again."
                                }
                                busy = false
                            }
                        }
                        Text("Disconnecting pauses updates and keeps the folder and its existing pins.")
                            .font(.callout).foregroundStyle(Color.primary.opacity(0.75))
                    }
                    if let error { Text(error).font(.callout).foregroundStyle(.red).accessibilityLabel(error) }
                }.padding(.trailing, 6)
            }.disabled(busy)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(folder == nil ? "Add Live Folder" : "Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(!valid || busy)
            }
        }.padding(26).frame(width: 430, height: 570)
            .opacity(available ? 1 : 0).allowsHitTesting(available).accessibilityHidden(!available)
            .onAppear { initialFocus = true }
            .onChange(of: available) { if !available { task?.cancel(); secret = ""; dismiss() } }
            .onDisappear {
                task?.cancel(); secret = ""
            }
    }

    private var tokenHelp: URL {
        switch service {
        case .github:
            URL(
                string:
                    "https://docs.github.com/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens"
            )!
        case .gitlab: URL(string: "https://docs.gitlab.com/user/profile/personal_access_tokens/")!
        case .linear: URL(string: "https://linear.app/docs/api-and-webhooks")!
        case .jira:
            URL(
                string:
                    "https://support.atlassian.com/atlassian-account/docs/manage-api-tokens-for-your-atlassian-account/"
            )!
        case .feeds: URL(string: "https://www.rssboard.org/rss-specification")!
        }
    }

    private func save() {
        guard valid, !busy else { return }
        busy = true
        error = nil
        task = Task {
            do {
                try await store.liveFolders.configure(configuration, spaceID: spaceID, secret: secret, user: user)
                secret = ""
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                self.error =
                    useWebsite
                    ? "Couldn’t save this website connection. Check its account or workspace address."
                    : "Couldn’t save this connection. Check the address and Keychain access, then try again."
            }
            busy = false
        }
    }
}
