#if os(iOS)
    import AvenCore
    import Foundation
    import SwiftUI
    import UniformTypeIdentifiers

    @MainActor
    struct UIKitWorkspaceMigration: View {
        let workspace: Workspace
        let recoveryFiles: [URL]
        let commit: (WorkspaceFileMigration.Change) throws -> WorkspaceFileMigration.Outcome

        @Environment(\.dismiss) private var dismiss
        @State private var kind: ImportKind?
        @State private var loading = false
        @State private var failure: String?
        @State private var preview: ImportedFile?
        @State private var filename: String?
        @State private var outcome: String?
        @State private var selectedSpace: UUID?
        @State private var picking = false
        @State private var exporting = false
        @State private var export: WorkspaceBackupDocument?
        @State private var exportName = "Aven Workspace"
        @AccessibilityFocusState private var statusFocused: Bool

        private enum ImportKind {
            case backup, bookmarks

            var contentTypes: [UTType] {
                switch self {
                case .backup: [.json]
                case .bookmarks:
                    [.html, .plainText, .json, .propertyList]
                        + ["md", "markdown"].compactMap { UTType(filenameExtension: $0) }
                }
            }
        }

        private enum ImportedFile: Sendable {
            case backup(Workspace)
            case bookmarks(BookmarkImport)

            static func read(_ file: URL, kind: ImportKind) throws -> Self {
                switch kind {
                case .backup:
                    let data = try WorkspaceFile.read(file, maximumSize: WorkspaceRestorePolicy.maximumBackupSize)
                    return .backup(try WorkspaceRestorePolicy.decodeBackup(data))
                case .bookmarks:
                    return .bookmarks(try WorkspaceFile.bookmarks(file))
                }
            }
        }

        private var destination: AvenSpace? {
            workspace.spaces.first { $0.id == (selectedSpace ?? workspace.selectedSpaceID) }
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
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(loading) }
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
            .interactiveDismissDisabled(loading)
        }

        private var actions: some View {
            Section("Workspace Data") {
                Button("Export Aven Data", systemImage: "square.and.arrow.up") { exportWorkspace() }
                Button("Restore Aven Backup", systemImage: "arrow.counterclockwise") { pick(.backup) }
                Button("Import Bookmarks", systemImage: "bookmark") { pick(.bookmarks) }
            }.disabled(loading)
        }

        @ViewBuilder
        private var status: some View {
            if loading {
                Section { ProgressView("Reading File…") }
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
                }.disabled(loading)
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
                }
            }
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
            }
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
            loading = true
            Task {
                defer { loading = false }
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
