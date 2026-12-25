import AvenKit
import SwiftUI

struct ClearProfileHistory: View {
    @ObservedObject var store: AvenStore
    let profile: UUID

    var body: some View {
        if store.usesProfileData(profile) {
            Button("Clear Recent History…") {
                AvenPrompt(
                    title: "Clear recent browsing history?",
                    message:
                        "This removes all visits in this list. Visits in Earlier History are cleared separately.",
                    accept: "Clear History", destructive: true
                ).confirm { store.clearProfileHistory(profile) }
            }
        }
    }
}

struct ProfileHistorySheet: View {
    @ObservedObject var store: AvenStore
    @ObservedObject var profiles: LocalProfiles
    let profile: AvenProfile
    @State private var query = ""
    @State private var offset = 0
    @State private var rows: [HistoryMatch] = []
    @State private var loaded: Lookup?
    @State private var failed = false
    @FocusState private var searching: Bool

    private struct Lookup: Equatable {
        let query: String
        let offset: Int
        let revision: UUID
    }

    var body: some View {
        let lookup = Lookup(query: query, offset: offset, revision: profiles.historyRevision)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("History · " + profile.name).font(.title2).lineLimit(1)
                Spacer()
                Button("Done") { store.historyProfile = nil }.keyboardShortcut(.cancelAction)
            }
            TextField("Search history", text: $query).textFieldStyle(.roundedBorder).focused($searching)
                .onChange(of: query) { _, _ in offset = 0 }
            List {
                if !store.usesProfileData(profile.id) {
                    Text("Profile unavailable")
                } else if loaded != lookup {
                    ProgressView("Loading History")
                } else if failed {
                    Text("Couldn’t open browsing history.")
                } else if rows.isEmpty {
                    Text("No matching visits in the past 90 days.")
                } else {
                    ForEach(rows.prefix(100)) { row in
                        Button {
                            store.openHistoryDestination(row.url, profile: profile.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(row.displayTitle).lineLimit(1)
                                    Text(row.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(row.visitedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .id(lookup.offset)
            HStack {
                if store.engine != nil {
                    Button("Earlier History") {
                        store.openHistoryDestination(URL(string: "chrome://history")!, profile: profile.id)
                    }
                }
                ClearProfileHistory(store: store, profile: profile.id)
                Spacer()
                Button("Newer") { offset -= 100 }.disabled(offset == 0)
                Button("Older") { offset += 100 }.disabled(loaded != lookup || rows.count <= 100)
            }
        }
        .padding(20).frame(minWidth: 540, idealWidth: 660, minHeight: 380, idealHeight: 520)
        .onAppear { searching = true }
        .onChange(of: profiles.historyRevision) { _, _ in offset = 0 }
        .task(id: lookup) {
            do {
                try await Task.sleep(for: .milliseconds(120))
                let page = try await store.historyPage(profile: profile.id, query: lookup.query, offset: lookup.offset)
                guard !Task.isCancelled else { return }
                rows = page
                failed = false
            } catch {
                guard !Task.isCancelled else { return }
                rows = []
                failed = true
            }
            loaded = lookup
        }
    }
}
