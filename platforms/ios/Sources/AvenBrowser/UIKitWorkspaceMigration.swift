#if os(iOS)
    import AvenCore
    import AvenWebKit
    import Foundation
    import SwiftUI
    import UniformTypeIdentifiers

    @MainActor
    struct UIKitWorkspaceMigration: View {
        let workspace: Workspace
        let recoveryFiles: [URL]
        let commit: (WorkspaceFileMigration.Change) throws -> WorkspaceFileMigration.Outcome
        let importHistory: (WebKitHistory.HistoryImport, UUID) async throws -> ProfileImportSummary
        let importCookies: (WebKitCookieImport, String) async throws -> ProfileImportSummary

        @Environment(\.dismiss) private var dismiss
        @State private var kind: ImportKind?
        @State private var work: Work?
        @State private var failure: String?
        @State private var preview: ImportedFile?
        @State private var filename: String?
        @State private var outcome: String?
        @State private var selectedSpace: UUID?
        @State private var selectedProfile: UUID?
        @State private var cookieProfileName = ""
        @State private var picking = false
        @State private var exporting = false
        @State private var export: WorkspaceBackupDocument?
        @State private var exportName = "Aven Workspace"
        @AccessibilityFocusState private var statusFocused: Bool

        private enum Work {
            case reading, importingHistory, importingCookies

            var title: String {
                switch self {
                case .reading: "Reading File…"
                case .importingHistory: "Importing History…"
                case .importingCookies: "Importing Cookies…"
                }
            }
        }

        private enum ImportKind {
            case backup, bookmarks, history, cookies

            var contentTypes: [UTType] {
                switch self {
                case .backup: [.json]
                case .bookmarks:
                    [.html, .plainText, .json, .propertyList]
                        + ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }
                case .history, .cookies: [.data]
                }
            }
        }

        private enum ImportedFile: Sendable {
            case backup(Workspace)
            case bookmarks(BookmarkImport)
            case history(WebKitHistory.HistoryImport)
            case cookies(WebKitCookieImport)

            static func read(_ file: URL, kind: ImportKind) throws -> Self {
                switch kind {
                case .backup:
                    let data = try WorkspaceFile.read(file, maximumSize: WorkspaceRestorePolicy.maximumBackupSize)
                    return .backup(try WorkspaceRestorePolicy.decodeBackup(data))
                case .bookmarks:
                    return .bookmarks(try WorkspaceFile.bookmarks(file))
                case .history:
                    return .history(try WorkspaceFile.history(file, now: Date()))
                case .cookies:
                    return .cookies(try WorkspaceFile.cookies(file, now: Date()))
                }
            }
        }

        private var destination: AvenSpace? {
            workspace.spaces.first { $0.id == (selectedSpace ?? workspace.selectedSpaceID) }
        }

        private var defaultHistoryProfile: UUID? {
            workspace.spaces.first { $0.id == workspace.selectedSpaceID }?.profileID
        }

        private var historyDestination: UUID? {
            let id = selectedProfile ?? defaultHistoryProfile
            return workspace.profiles.first { $0.id == id }?.id
        }

        var body: some View {
            NavigationStack {
                Form {
                    if let preview, failure == nil, outcome == nil {
                        previewSection(preview)
                    } else {
                        actions
                        status
                        recoveries
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let preview, failure == nil, outcome == nil {
                        previewActions(preview)
                    }
                }
                .navigationTitle("Workspace Data")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(work != nil) }
                }
                .fileImporter(isPresented: $picking, allowedContentTypes: kind?.contentTypes ?? [.json]) { result in
                    receive(result)
                }
                .fileExporter(
                    isPresented: $exporting, document: export, contentTypes: [.json], defaultFilename: exportName,
                    onCompletion: { result in
                        export = nil
                        switch result {
                        case .success: showOutcome("Aven backup exported.")
                        case .failure(let error): showFailure(error)
                        }
                    },
                    onCancellation: { export = nil }
                )
            }
            .interactiveDismissDisabled(work != nil)
        }

        private var actions: some View {
            Section {
                Button("Export Aven Data", systemImage: "square.and.arrow.up") { exportWorkspace() }
                Button("Restore Aven Backup", systemImage: "arrow.counterclockwise") { pick(.backup) }
                Button("Import Bookmarks", systemImage: "bookmark") { pick(.bookmarks) }
                Button("Import History", systemImage: "clock") { pick(.history) }
                    .accessibilityIdentifier("choose-history-file")
                Button("Import Cookies", systemImage: "network") { pick(.cookies) }
                    .accessibilityIdentifier("choose-cookie-file")
            } header: {
                Text("Workspace Data")
            } footer: {
                Text(
                    "Import History accepts Safari or Chrome JSON and a copied Chrome, Firefox, or Zen history database."
                )
            }
            .disabled(work != nil)
        }

        @ViewBuilder
        private var status: some View {
            if let work {
                Section { ProgressView(work.title) }
            } else if let failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .accessibilityFocused($statusFocused)
                }
            } else if let outcome {
                Section {
                    Label(outcome, systemImage: "checkmark.circle")
                        .accessibilityFocused($statusFocused)
                }
            }
        }

        @ViewBuilder
        private var recoveries: some View {
            if !recoveryFiles.isEmpty {
                Section("Recovery Backups") {
                    ForEach(recoveryFiles, id: \.self) { file in
                        Button {
                            exportWorkspace(recovery: file)
                        } label: {
                            Label(recoveryLabel(file), systemImage: "square.and.arrow.up")
                        }
                    }
                }.disabled(work != nil)
            }
        }

        private func previewActions(_ file: ImportedFile) -> some View {
            HStack {
                Button("Cancel", role: .cancel) { preview = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                switch file {
                case .backup(let backup):
                    Button("Restore Workspace", role: .destructive) { apply(.restore(backup)) }
                case .bookmarks(let bookmarks):
                    if let destination {
                        Button("Import Bookmarks") { apply(.bookmarks(bookmarks, space: destination.id)) }
                            .disabled(bookmarks.preview(in: destination).pins == 0)
                            .accessibilityIdentifier("import-preview-confirm")
                    }
                case .history(let history):
                    if work == .importingHistory {
                        ProgressView(Work.importingHistory.title)
                    } else {
                        Button("Import History") { applyHistory(history) }
                            .disabled(history.count == 0 || historyDestination == nil)
                            .accessibilityIdentifier("import-history-confirm")
                    }
                case .cookies(let cookies):
                    if work == .importingCookies {
                        ProgressView(Work.importingCookies.title)
                    } else {
                        Button("Import into New Profile") { applyCookies(cookies) }
                            .disabled(cookies.count == 0 || BrowserEditorInput.name(cookieProfileName).isEmpty)
                            .accessibilityIdentifier("import-cookies-confirm")
                    }
                }
            }
            .disabled(work != nil)
            .buttonStyle(.bordered)
            .controlSize(.large)
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(.bar)
        }

        @ViewBuilder
        private func previewSection(_ file: ImportedFile) -> some View {
            switch file {
            case .backup(let backup):
                let summary = RestorePreview(backup: backup, existing: workspace)
                Section("Restore Preview") {
                    chosenFilename
                    LabeledContent("Spaces", value: summary.spaces.formatted())
                    LabeledContent("Profiles", value: summary.profiles.formatted())
                    LabeledContent("Tabs", value: summary.tabs.formatted())
                    LabeledContent("Archived links", value: summary.archived.formatted())
                    if !summary.sampleSpaces.isEmpty {
                        Text(summary.sampleSpaces.joined(separator: ", ")).foregroundStyle(.secondary)
                    }
                    if summary.matching == 1 {
                        Text("One matching profile will reuse its local website data.").foregroundStyle(.secondary)
                    } else if summary.matching > 1 {
                        Text("\(summary.matching) matching profiles will reuse their local website data.")
                            .foregroundStyle(.secondary)
                    }
                    Text(
                        "Restoring replaces this workspace and closes its open pages. Aven saves a recovery copy first."
                    )
                    .foregroundStyle(.secondary)
                }
            case .bookmarks(let bookmarks):
                Section("Import Preview") {
                    chosenFilename
                    Picker(
                        "Destination Space",
                        selection: Binding(
                            get: { selectedSpace ?? workspace.selectedSpaceID },
                            set: { selectedSpace = $0 }
                        )
                    ) {
                        ForEach(workspace.spaces) { Text($0.name).tag($0.id) }
                    }
                    if let destination {
                        let summary = bookmarks.preview(in: destination)
                        bookmarkSummary(summary)
                        ForEach(Array(summary.sampleTitles.enumerated()), id: \.offset) { _, title in
                            Text(title).lineLimit(2)
                        }
                        if summary.flattened {
                            Text("Nested folders use their full path as the folder name.").foregroundStyle(.secondary)
                        }
                    }
                }
            case .history(let history):
                Section("History Import Preview") {
                    chosenFilename
                    Picker(
                        "Destination Profile",
                        selection: Binding(
                            get: { selectedProfile ?? defaultHistoryProfile },
                            set: { selectedProfile = $0 }
                        )
                    ) {
                        ForEach(workspace.profiles) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .disabled(work != nil)
                    .accessibilityIdentifier("history-import-profile")
                    LabeledContent("Destinations ready", value: history.count.formatted())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Destinations ready")
                        .accessibilityValue(history.count.formatted())
                        .accessibilityIdentifier("history-import-ready")
                    LabeledContent("Source entries skipped", value: history.skipped.formatted())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Source entries skipped")
                        .accessibilityValue(history.skipped.formatted())
                        .accessibilityIdentifier("history-import-skipped")
                    Text(
                        "Spaces sharing this profile can see its history. Aven keeps the latest visit for each address from the past 90 days."
                    )
                    .foregroundStyle(.secondary)
                    Text("Existing visits at the same time or later stay as they are.")
                        .foregroundStyle(.secondary)
                    if historyDestination == nil {
                        Text("Choose an available destination profile.").foregroundStyle(.secondary)
                    }
                }
            case .cookies(let cookies):
                Section("Cookie Import Preview") {
                    chosenFilename
                    TextField("New Profile Name", text: $cookieProfileName)
                        .disabled(work != nil)
                        .accessibilityIdentifier("cookie-profile-name")
                    cookieCount("Cookies ready", cookies.count, id: "cookie-import-ready")
                    cookieCount("Unsupported or expired entries", cookies.unsupported, id: "cookie-import-unsupported")
                    cookieCount("Duplicate entries", cookies.duplicates, id: "cookie-import-duplicates")
                    Text("Cookies can carry sign-ins. Import files you trust into a new profile.")
                        .foregroundStyle(.secondary)
                }
            }
        }

        private func cookieCount(_ label: String, _ value: Int, id: String) -> some View {
            LabeledContent(label, value: value.formatted())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityValue(value.formatted())
                .accessibilityIdentifier(id)
        }

        @ViewBuilder
        private var chosenFilename: some View {
            if let filename {
                Text(filename).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
        }

        @ViewBuilder
        private func bookmarkSummary(_ summary: BookmarkImport.Summary) -> some View {
            LabeledContent("Pins to add", value: summary.pins.formatted())
            LabeledContent("New folders", value: summary.folders.formatted())
            LabeledContent("Matching folders", value: summary.reusedFolders.formatted())
            LabeledContent("Duplicates skipped", value: summary.duplicates.formatted())
            LabeledContent("Unsupported links skipped", value: summary.skipped.formatted())
        }

        private func pick(_ kind: ImportKind) {
            self.kind = kind
            reset()
            picking = true
        }

        private func receive(_ result: Result<URL, any Error>) {
            guard let kind else { return }
            work = .reading
            Task {
                defer { work = nil }
                do {
                    let url = try result.get()
                    let parsed = try await Task.detached(priority: .userInitiated) {
                        try ImportedFile.read(url, kind: kind)
                    }.value
                    preview = parsed
                    filename = url.lastPathComponent
                } catch {
                    showFailure(error)
                }
            }
        }

        private func applyHistory(_ history: WebKitHistory.HistoryImport) {
            guard work == nil, let profile = historyDestination, history.count > 0 else { return }
            work = .importingHistory
            Task {
                defer { work = nil }
                do {
                    let summary = try await importHistory(history, profile)
                    preview = nil
                    let skipped = summary.skipped == 1 ? "1 entry skipped." : "\(summary.skipped) entries skipped."
                    if summary.imported == 0 {
                        showOutcome("No browsing history changed. \(skipped)")
                    } else if summary.imported == 1 {
                        showOutcome("1 destination imported. \(skipped)")
                    } else {
                        showOutcome("\(summary.imported) destinations imported. \(skipped)")
                    }
                } catch {
                    showFailure(error)
                }
            }
        }

        private func applyCookies(_ cookies: WebKitCookieImport) {
            let name = BrowserEditorInput.name(cookieProfileName)
            guard work == nil, !name.isEmpty, cookies.count > 0 else { return }
            work = .importingCookies
            Task {
                defer { work = nil }
                do {
                    let summary = try await importCookies(cookies, name)
                    preview = nil
                    if summary.imported == 0 {
                        showOutcome("No cookies imported. \(summary.skipped) skipped.")
                    } else {
                        let count = summary.imported == 1 ? "1 cookie" : "\(summary.imported) cookies"
                        showOutcome("\(count) imported into \(name). \(summary.skipped) skipped.")
                    }
                } catch {
                    showFailure(error)
                }
            }
        }

        private func apply(_ change: WorkspaceFileMigration.Change) {
            do {
                let result = try commit(change)
                preview = nil
                switch result {
                case .restored: showOutcome("Workspace restored. The previous workspace is in Recovery Backups.")
                case .bookmarks(let summary):
                    showOutcome(
                        "\(summary.pins) pins imported. \(summary.duplicates) duplicates and \(summary.skipped) unsupported links skipped."
                    )
                }
            } catch {
                showFailure(error)
            }
        }

        private func exportWorkspace(recovery: URL? = nil) {
            reset()
            do {
                let data: Data
                if let recovery {
                    data = try WorkspaceFile.readLocal(recovery, maximumSize: WorkspaceRestorePolicy.maximumBackupSize)
                } else {
                    data = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: false)
                }
                export = WorkspaceBackupDocument(data: data)
                exportName = recovery?.deletingPathExtension().lastPathComponent ?? "Aven Workspace"
                exporting = true
            } catch {
                showFailure(error)
            }
        }

        private func recoveryLabel(_ file: URL) -> String {
            let name = file.deletingPathExtension().lastPathComponent
            let date = String(name.dropFirst("Aven Workspace ".count).prefix(19))
            return "Export backup from \(date.replacingOccurrences(of: "T", with: " "))"
        }

        private func reset() {
            failure = nil
            outcome = nil
            preview = nil
            filename = nil
            selectedSpace = nil
            selectedProfile = nil
            cookieProfileName = ""
        }

        private func showFailure(_ error: Error) {
            preview = nil
            failure = error.localizedDescription
            statusFocused = true
        }

        private func showOutcome(_ text: String) {
            outcome = text
            statusFocused = true
        }
    }

    private struct WorkspaceBackupDocument: FileDocument {
        static let readableContentTypes: [UTType] = [.json]
        let data: Data

        init(data: Data) { self.data = data }

        init(configuration: ReadConfiguration) throws {
            guard let data = configuration.file.regularFileContents else {
                throw WorkspaceMigrationError.unreadableFile
            }
            self.data = data
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }
    }
#endif
