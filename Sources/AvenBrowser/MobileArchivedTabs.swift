#if os(iOS)
    import AvenCore
    import SwiftUI

    struct MobileArchivedTabs: View {
        @ObservedObject var store: WebKitWorkspace
        let dismiss: () -> Void

        @State private var query = ""
        @State private var confirmsClear = false
        @State private var problem: String?

        private var hasArchive: Bool { store.workspace.archivedTabs?.isEmpty == false }

        var body: some View {
            let matches = store.workspace.archiveMatches(query)
            List {
                if matches.isEmpty {
                    if hasArchive {
                        ContentUnavailableView.search(text: query)
                            .listRowBackground(Color.clear)
                    } else {
                        ContentUnavailableView(
                            "No Archived Tabs", systemImage: "archivebox",
                            description: Text("Closed tabs appear here. Tap one to restore it.")
                        ).listRowBackground(Color.clear)
                    }
                }
                ForEach(matches) { record in
                    archiveRow(record)
                }
            }
            .searchable(
                text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Archived Tabs"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear Archive…", systemImage: "trash", role: .destructive) { confirmsClear = true }
                        .labelStyle(.iconOnly)
                        .disabled(!hasArchive)
                }
            }
            .alert(store.isPrivate ? "Clear Private Archive?" : "Clear Archived Tabs?", isPresented: $confirmsClear) {
                Button("Cancel", role: .cancel) {}
                Button("Clear Archive", role: .destructive, action: clear)
            } message: {
                Text(clearMessage)
            }
            .alert(
                "Archived Tabs",
                isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
            ) {
                Button("OK", role: .cancel) { problem = nil }
            } message: {
                Text(problem ?? "")
            }
        }

        private var clearMessage: String {
            if store.isPrivate {
                return "This removes closed tabs from this private session. Open tabs and downloads will stay."
            }
            if store.hasRetainedGlances() {
                return
                    "This removes archived tabs from every profile. Live archived Glances will close, and unsaved changes may be lost. Open tabs, pins and downloads will stay."
            }
            return "This removes archived tabs from every profile. Open tabs, pins and downloads will stay."
        }

        private func archiveRow(_ record: ArchivedTab) -> some View {
            let tab = record.tab
            let host = tab.url.host ?? ""
            let closed = record.closedAt.formatted(.relative(presentation: .named))
            return Button {
                restore(record.id)
            } label: {
                HStack(spacing: 12) {
                    icon(tab).frame(width: 24, height: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tab.displayTitle).font(.body.weight(.medium)).lineLimit(2)
                        if !host.isEmpty { Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        Text(closed).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "arrow.uturn.backward").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.displayTitle)
            .accessibilityValue(host.isEmpty ? closed : "\(host), \(closed)")
            .accessibilityHint("Restores the tab")
            .accessibilityIdentifier("archived-tab-\(record.id.uuidString)")
        }

        @ViewBuilder private func icon(_ tab: AvenTab) -> some View {
            if let custom = tab.icon {
                Text(custom).font(.body)
            } else if let data = tab.faviconData, let favicon = UIImage(data: data) {
                Image(uiImage: favicon).resizable().scaledToFit()
            } else {
                Image(systemName: "globe").foregroundStyle(.secondary)
            }
        }

        private func restore(_ id: UUID) {
            do {
                if try store.restoreArchivedTab(id) { dismiss() } else { problem = "Aven couldn’t reopen this tab." }
            } catch {
                problem = error.localizedDescription
            }
        }

        private func clear() {
            do { try store.clearArchivedTabs() } catch {
                problem = "Aven couldn’t clear the archive. The archived tabs were kept."
            }
        }
    }
#endif
