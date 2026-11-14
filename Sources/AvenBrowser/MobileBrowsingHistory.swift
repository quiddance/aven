#if os(iOS)
    import AvenCore
    import SwiftUI

    struct MobileBrowsingHistory: View {
        @ObservedObject var store: WebKitWorkspace
        let dismiss: () -> Void

        @State private var profileID: UUID?
        @State private var query = ""
        @State private var rows: [HistoryMatch] = []
        @State private var loaded: Lookup?
        @State private var canLoadMore = false
        @State private var reloading = false
        @State private var revision = UUID()
        @State private var clearing = false
        @State private var clearTarget: AvenProfile?
        @State private var problem: String?

        private struct Lookup: Equatable {
            let profile: UUID
            let query: String
            let revision: UUID
        }

        private static let pageSize = 100
        private var profile: AvenProfile? {
            store.workspace.profiles.first { $0.id == (profileID ?? store.commandProfileID(editingCurrent: true)) }
        }
        private var lookup: Lookup? {
            profile.map { Lookup(profile: $0.id, query: query, revision: revision) }
        }
        private var visibleRows: [HistoryMatch] { loaded == lookup && !store.isPrivate ? rows : [] }

        var body: some View {
            Group {
                if store.isPrivate || profile == nil {
                    ContentUnavailableView("History Unavailable", systemImage: "clock")
                } else {
                    List {
                        Section {
                            if let profile {
                                Picker(
                                    "Profile",
                                    selection: Binding(
                                        get: { profile.id }, set: { profileID = $0 })
                                ) {
                                    ForEach(store.workspace.profiles) { profile in
                                        Text(profile.name).tag(profile.id)
                                    }
                                }
                                .accessibilityIdentifier("history-profile")
                                .disabled(clearing)
                            }
                        }
                        if let problem {
                            Section {
                                Text(problem).foregroundStyle(.secondary)
                                Button("Retry") { revision = UUID() }
                            }
                        }
                        if visibleRows.isEmpty && problem == nil {
                            if loaded != lookup || clearing {
                                ProgressView("Loading History")
                            } else {
                                ContentUnavailableView(
                                    query.isEmpty ? "No Browsing History" : "No Matching History",
                                    systemImage: query.isEmpty ? "clock" : "magnifyingglass"
                                ).listRowBackground(Color.clear)
                            }
                        } else {
                            ForEach(visibleRows) { row in
                                Button {
                                    if let profile {
                                        store.openHistory(row, profile: profile.id)
                                        dismiss()
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.displayTitle).lineLimit(2)
                                        Text(CommandBarResult.displayAddress(row.url)).lineLimit(1)
                                            .foregroundStyle(.secondary).font(.caption)
                                        Text(row.visitedAt.formatted(date: .abbreviated, time: .shortened))
                                            .foregroundStyle(.secondary).font(.caption)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("history-visit")
                            }
                            if canLoadMore && loaded == lookup {
                                Button(reloading ? "Loading…" : "Load More") {
                                    if let lookup { Task { await load(lookup, append: true) } }
                                }.disabled(reloading || clearing)
                            }
                        }
                        Section {
                            Button("Clear Browsing History…", role: .destructive) {
                                clearTarget = profile
                            }.disabled(clearing || (visibleRows.isEmpty && query.isEmpty && problem == nil))
                        }
                    }
                    .searchable(text: $query, prompt: "Search History")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .alert(
                "Clear Browsing History?",
                isPresented: Binding(get: { clearTarget != nil }, set: { if !$0 { clearTarget = nil } }),
                presenting: clearTarget
            ) { profile in
                Button("Cancel", role: .cancel) { clearTarget = nil }
                Button("Clear History", role: .destructive) { Task { await clear(profile) } }
            } message: { profile in
                Text(
                    "Clear saved visits for \(profile.name). Open tabs, their Back and Forward lists, and website data are kept."
                )
            }
            .task(id: lookup) {
                if let lookup { await load(lookup, append: false) }
            }
        }

        @MainActor private func load(_ request: Lookup, append: Bool) async {
            let offset = append ? rows.count : 0
            if append {
                guard !reloading, !clearing, loaded == request else { return }
                reloading = true
            } else {
                reloading = false
                problem = nil
            }
            do {
                let page = try await store.historyMatches(
                    request.query, profile: request.profile, limit: Self.pageSize + 1, offset: offset)
                guard !Task.isCancelled, request == lookup, !clearing else { return }
                let additions = page.prefix(Self.pageSize)
                if append {
                    let existing = Set(rows.map(\.id))
                    rows.append(contentsOf: additions.filter { !existing.contains($0.id) })
                } else {
                    rows = Array(additions)
                }
                canLoadMore = page.count > Self.pageSize
                loaded = request
                reloading = false
            } catch {
                guard !Task.isCancelled, request == lookup, !clearing else { return }
                problem = "Couldn’t open browsing history."
                loaded = request
                if !append { rows = [] }
                reloading = false
            }
        }

        @MainActor private func clear(_ profile: AvenProfile) async {
            clearTarget = nil
            clearing = true
            do {
                try await store.clearHistory(profile: profile.id)
                revision = UUID()
            } catch {
                problem = "Couldn’t clear browsing history."
            }
            clearing = false
        }
    }

    struct MobileSearchSettings: View {
        @ObservedObject var store: WebKitWorkspace
        @State private var profileID: UUID?
        @State private var problem = false

        private var profile: AvenProfile? {
            store.workspace.profiles.first { $0.id == (profileID ?? store.commandProfileID(editingCurrent: true)) }
        }

        var body: some View {
            Form {
                if let profile, !store.isPrivate {
                    let preferences = profile.preferences ?? ProfilePreferences()
                    Picker("Profile", selection: Binding(get: { profile.id }, set: { profileID = $0 })) {
                        ForEach(store.workspace.profiles) { profile in
                            Text(profile.name).tag(profile.id)
                        }
                    }
                    Section {
                        Picker(
                            "Search Engine",
                            selection: Binding(
                                get: { preferences.searchEngine },
                                set: { update(profile.id, engine: $0, suggestions: preferences.suggestions) }
                            )
                        ) {
                            ForEach(SearchEngine.allCases) { engine in Text(engine.rawValue).tag(engine) }
                        }
                        Toggle(
                            "Search Suggestions",
                            isOn: Binding(
                                get: { preferences.suggestions },
                                set: { update(profile.id, engine: preferences.searchEngine, suggestions: $0) }
                            ))
                    } footer: {
                        Text(
                            "When enabled, Aven sends eligible address bar searches to your search engine as you type.")
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .alert("Couldn’t Save Search Settings", isPresented: $problem) {
                Button("OK", role: .cancel) {}
            }
        }

        private func update(_ profile: UUID, engine: SearchEngine, suggestions: Bool) {
            do {
                try store.updateSearchPreferences(profile: profile, engine: engine, suggestions: suggestions)
            } catch {
                problem = true
            }
        }
    }
#endif
