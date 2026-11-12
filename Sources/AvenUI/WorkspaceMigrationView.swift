import AvenKit
import SwiftUI
import UniformTypeIdentifiers

enum WorkspaceMigrationMode: String, Identifiable, Sendable {
    case links, backup

    var id: Self { self }
    var title: String {
        switch self {
        case .links: "Import Browser Links"
        case .backup: "Restore Aven Backup"
        }
    }

    var types: [UTType] {
        switch self {
        case .links: [.html, .zip, UTType(filenameExtension: "md") ?? .plainText]
        case .backup: [.json]
        }
    }
}

struct WorkspaceMigrationView: View {
    private enum Contents: Sendable {
        case links(BookmarkImport)
        case backup(Workspace)
        case history(BrowserHistoryImport)
        case passwords(URL)
        case cookies(BrowserCookieImport)
    }

    private enum Category: String, CaseIterable, Identifiable {
        case links = "Bookmarks"
        case history = "History"
        case passwords = "Passwords"
        case cookies = "Cookies"

        var id: Self { self }

        var types: [UTType] {
            switch self {
            case .links: WorkspaceMigrationMode.links.types
            case .passwords: [.commaSeparatedText]
            case .history, .cookies: [.json, .data]
            }
        }

        var instructions: String {
            switch self {
            case .links:
                "Choose bookmark HTML, an Arc Markdown export, or a Safari ZIP with Bookmarks selected."
            case .history:
                "Choose Safari or Chrome history JSON, or a copy of Firefox or Zen’s places.sqlite or Chrome’s History database. Quit the source browser before copying a database."
            case .passwords:
                "Choose a password CSV exported by your browser or password manager. Aven adds new logins to the selected profile’s password store and keeps existing passwords on conflicts."
            case .cookies:
                "Choose a Firefox or Zen cookies.sqlite backup made after quitting the source browser, or a compatible cookie JSON export. Cookies can carry active sign-ins. Only import a file you trust."
            }
        }
    }

    @ObservedObject var store: AvenStore
    let mode: WorkspaceMigrationMode
    var source: ImportBrowser?
    var onClose: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var destination: UUID?
    @State private var profile: UUID?
    @State private var category = Category.links
    @State private var applying = false
    @State private var choosingFile = false
    @State private var reading = false
    @State private var filename: String?
    @State private var contents: Contents?
    @State private var failure: String?
    @State private var completed: String?

    private var selectedSpace: AvenSpace? {
        store.workspace.spaces.first { $0.id == (destination ?? store.space.id) }
    }

    private var destinationProfile: UUID { profile ?? store.space.profileID }
    private var importingProfileData: Bool { mode == .links && category != .links }

    var body: some View {
        let linkSummary = previewLinks
        VStack(alignment: .leading, spacing: 16) {
            Text(mode == .links ? "Import Browser Data" : mode.title).font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let completed {
                Text(completed).accessibilityAddTraits(.updatesFrequently)
                HStack {
                    if mode == .links {
                        Button("Import More…", action: reset)
                    }
                    Spacer()
                    Button("Done", action: close).keyboardShortcut(.defaultAction)
                }
            } else {
                if mode == .links {
                    Picker("Data to import", selection: $category) {
                        ForEach(Category.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(reading || applying)
                    .onChange(of: category) { reset() }
                }
                Text(
                    mode == .backup
                        ? "Choose an Aven workspace JSON export to preview what will be restored."
                        : (category == .links
                            ? source?.exportInstructions ?? category.instructions : category.instructions)
                ).foregroundStyle(.secondary)
                HStack {
                    Button("Choose File…") { choosingFile = true }
                        .disabled(reading || applying || (importingProfileData && store.engine == nil))
                    if reading || applying { ProgressView().controlSize(.small) }
                    if let filename {
                        Text(verbatim: filename).lineLimit(1).truncationMode(.middle)
                    }
                }
                if importingProfileData {
                    Picker(
                        "Destination Profile",
                        selection: Binding(get: { destinationProfile }, set: { profile = $0 })
                    ) {
                        ForEach(store.workspace.profiles) { Text($0.name).tag($0.id) }
                    }
                    .disabled(applying)
                    Text("Spaces using this profile share the imported data.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if mode == .links {
                    Picker(
                        "Destination Space",
                        selection: Binding(get: { destination ?? store.space.id }, set: { destination = $0 })
                    ) {
                        ForEach(store.workspace.spaces) { Text($0.name).tag($0.id) }
                    }
                }
                if let contents { preview(contents, linkSummary: linkSummary) }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
                HStack {
                    Spacer()
                    Button("Cancel", action: close).keyboardShortcut(.cancelAction).disabled(applying)
                    Button(mode == .backup ? "Restore on Next Launch" : "Import " + category.rawValue, action: apply)
                        .disabled(!canApply(linkSummary) || reading || applying)
                }
            }
        }
        .padding(24)
        .frame(width: onClose == nil ? 520 : nil, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .interactiveDismissDisabled(applying)
        .fileImporter(
            isPresented: $choosingFile, allowedContentTypes: mode == .backup ? mode.types : category.types,
            onCompletion: read)
    }

    private func close() {
        guard !applying else { return }
        if let onClose { onClose() } else { dismiss() }
    }

    @ViewBuilder
    private func preview(_ contents: Contents, linkSummary: BookmarkImport.Summary?) -> some View {
        switch contents {
        case .links:
            if let summary = linkSummary {
                SettingsGroup("Import preview") {
                    Text(summaryText(summary))
                    if !summary.sampleTitles.isEmpty {
                        Text(summary.sampleTitles.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                    }
                    if summary.flattened {
                        Text("Nested folders appear as single folders named with their full path.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        case .history(let history):
            SettingsGroup("Import preview") {
                Text(counted(history.count, "visit") + " ready to import")
                if history.skipped > 0 { Text(counted(history.skipped, "unsupported visit") + " skipped") }
            }
        case .passwords:
            SettingsGroup("Local password import") {
                Text("Aven reads the CSV when you choose Import Passwords. The export stays on disk in readable form.")
            }
        case .cookies(let cookies):
            SettingsGroup("Import preview") {
                Text(counted(cookies.count, "cookie") + " ready to import")
                if cookies.skipped > 0 { Text(counted(cookies.skipped, "unsupported cookie") + " skipped") }
            }
        case .backup(let backup):
            let tabs = backup.spaces.reduce(0) { $0 + $1.tabs.count }
            let archived = (backup.archivedTabs?.count ?? 0) + (backup.glances?.count ?? 0)
            let existingProfiles = Set(store.workspace.profiles.map(\.id))
            let matching = backup.profiles.filter { existingProfiles.contains($0.id) }.count
            SettingsGroup("Restore preview") {
                Text(
                    [
                        counted(backup.spaces.count, "Space"), counted(backup.profiles.count, "profile"),
                        counted(tabs, "tab"), counted(archived, "archived link"),
                    ].joined(separator: ", "))
                Text(backup.spaces.prefix(5).map(\.name).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text("Replaces your workspace at the next launch. Aven saves a recovery copy first.")
                Text("Restored tabs stay unloaded. Any Glance links go to Archived Tabs.")
                Text("\(counted(matching, "matching profile")) will use existing local browsing data.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var previewLinks: BookmarkImport.Summary? {
        guard case .links(let bookmarks) = contents, let selectedSpace else { return nil }
        return bookmarks.preview(in: selectedSpace)
    }

    private func canApply(_ linkSummary: BookmarkImport.Summary?) -> Bool {
        switch contents {
        case .links:
            (linkSummary?.pins ?? 0) > 0
        case .history(let data):
            data.count > 0
        case .passwords:
            true
        case .cookies(let data):
            data.count > 0
        case .backup:
            !store.workspaceRestoreScheduled
        case nil:
            false
        }
    }

    private func reset() {
        failure = nil
        contents = nil
        filename = nil
        completed = nil
    }

    private func read(_ result: Result<URL, Error>) {
        reset()
        reading = true
        let mode = mode
        let category = category
        Task {
            defer { reading = false }
            do {
                let url = try result.get()
                let parsed = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    if mode == .backup { return Contents.backup(try WorkspaceRestore.readBackup(url)) }
                    switch category {
                    case .links: return Contents.links(try BookmarkImport(file: url))
                    case .history: return Contents.history(try BrowserHistoryImport(file: url))
                    case .passwords: return Contents.passwords(url)
                    case .cookies: return Contents.cookies(try BrowserCookieImport(file: url))
                    }
                }.value
                contents = parsed
                filename = url.lastPathComponent
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func apply() {
        guard let contents, !applying else { return }
        failure = nil
        let targetProfile = destinationProfile
        let targetSpace = selectedSpace?.id
        applying = true
        Task {
            defer { applying = false }
            do {
                switch contents {
                case .links(let bookmarks):
                    guard let targetSpace else { return }
                    completed = summaryText(try store.importBookmarks(bookmarks, into: targetSpace))
                case .history(let history):
                    completed = summaryText(try await store.importHistory(history, into: targetProfile), label: "visit")
                case .passwords(let url):
                    completed = summaryText(
                        try await store.importPasswords(url, into: targetProfile), label: "password")
                case .cookies(let cookies):
                    completed = summaryText(
                        try await store.importCookies(cookies, into: targetProfile), label: "cookie")
                case .backup(let backup):
                    try store.scheduleWorkspaceRestore(backup)
                    completed = "Restore scheduled. Quit and reopen Aven when you’re ready."
                }
                self.contents = nil
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func summaryText(_ summary: ProfileImportSummary, label: String) -> String {
        counted(summary.imported, label) + " imported · " + counted(summary.skipped, label) + " skipped"
    }

    private func summaryText(_ summary: BookmarkImport.Summary) -> String {
        [
            counted(summary.pins, "pin"), counted(summary.folders, "new folder"),
            counted(summary.reusedFolders, "matching folder"),
            "\(counted(summary.duplicates, "duplicate")) skipped",
            "\(counted(summary.skipped, "unsupported link")) skipped",
        ].joined(separator: ", ")
    }

    private func counted(_ count: Int, _ label: String) -> String {
        "\(count) \(label)\(count == 1 ? "" : "s")"
    }
}
