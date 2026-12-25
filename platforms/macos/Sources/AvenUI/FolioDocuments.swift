#if AVEN_FOLIO_FILES
    import AvenCore
    import AvenKit
    import SwiftUI

    @MainActor
    enum FolioDocuments {
        static func available(_ store: AvenStore) -> Bool {
            !store.isPrivate && store.folios != nil && !store.isSpaceLocked(store.space.id)
                && store.isProfileAccessible(store.selectedProfileID)
        }

        /// Returning true consumes even an invalid document. A malformed
        /// package must never fall through to Chromium's file navigation.
        static func accept(_ url: URL, in store: AvenStore) -> Bool {
            guard FolioFiles.isDocument(url) else { return false }
            guard available(store) else {
                store.error = "Open an unlocked regular window to import a Folio."
                return true
            }
            store.pendingFolioFiles.append(url)
            importNext(in: store)
            return true
        }

        static func choose(in store: AvenStore) {
            guard available(store) else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [FolioFileFormat.folio.type]
            panel.allowsMultipleSelection = true
            panel.canChooseDirectories = false
            panel.prompt = "Import"
            guard panel.runModal() == .OK else { return }
            for url in panel.urls { _ = accept(url, in: store) }
        }

        static func cancel(in store: AvenStore) {
            if store.folioFileActivity == .importing { store.pendingFolioFiles.removeAll() }
            store.folioFileTask?.cancel()
        }

        private static func importNext(in store: AvenStore) {
            guard store.folioFileTask == nil, !store.pendingFolioFiles.isEmpty, let library = store.folios else {
                return
            }
            guard available(store) else {
                store.pendingFolioFiles.removeAll()
                store.error = "Open an unlocked regular window to import a Folio."
                return
            }
            store.commandBarPresented = false
            store.librarySection = .folios
            store.folioFileActivity = .importing
            store.folioFileTask = Task {
                defer {
                    store.folioFileTask = nil
                    store.folioFileActivity = nil
                    importNext(in: store)
                }
                var messages = [String]()
                var imported = 0
                while !Task.isCancelled && !store.pendingFolioFiles.isEmpty {
                    let url = store.pendingFolioFiles.removeFirst()
                    do {
                        let file = try await FolioArchive.load(url)
                        try Task.checkCancellation()
                        guard available(store) else { throw CocoaError(.fileWriteNoPermission) }
                        let id = try await library.importCopy(
                            title: file.title, drawing: file.drawing, media: file.media
                        ) {
                            available(store)
                        }
                        store.selectedFolioID = id
                        imported += 1
                        if file.missing > 0 {
                            messages.append(
                                "\(url.lastPathComponent) — Imported with missing attachments (\(file.missing)).")
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        messages.append("\(url.lastPathComponent) — Couldn’t import. \(error.localizedDescription)")
                    }
                }
                if !messages.isEmpty {
                    store.error = messages.joined(separator: "\n")
                } else if imported > 0 {
                    store.showToast(imported == 1 ? "Imported a private copy" : "Imported \(imported) private copies")
                }
            }
        }

        static func save(_ id: UUID, format: FolioFileFormat, in store: AvenStore) {
            guard available(store), let library = store.folios, let entry = library.entry(id),
                store.folioFileTask == nil
            else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [format.type]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = entry.name.replacingOccurrences(of: "/", with: "-") + "." + format.suffix
            panel.prompt = "Export"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            export(id, format: format, to: url, in: store)
        }

        static func export(_ id: UUID, format: FolioFileFormat, to url: URL, in store: AvenStore) {
            guard available(store), let library = store.folios, store.folioFileTask == nil else { return }
            guard FolioSession.prepareForLibraryAction(id, in: library), let entry = library.entry(id) else {
                store.error = "Wait for the media import to finish, then try again."
                return
            }
            let directory = library.mediaDirectory(id)
            store.folioFileActivity = .exporting
            store.folioFileTask = Task {
                defer {
                    store.folioFileTask = nil
                    store.folioFileActivity = nil
                    importNext(in: store)
                }
                do {
                    try FolioArchive.checkDestination(url, outside: library.directory)
                    let (data, missing) = try await FolioArchive.export(
                        title: entry.title, drawing: entry.drawing, directory: directory, format: format)
                    try Task.checkCancellation()
                    guard available(store) else { throw CocoaError(.fileWriteNoPermission) }
                    try await FolioArchive.save(data, to: url, outside: library.directory)
                    store.showToast(missing == 0 ? "Folio exported" : "Exported with \(missing) missing attachments")
                } catch is CancellationError {
                    return
                } catch {
                    store.error = "Couldn’t export Folio. " + error.localizedDescription
                }
            }
        }
    }

    struct FolioExportActions: View {
        let store: AvenStore
        let id: UUID

        var body: some View {
            ForEach(FolioFileFormat.allCases, id: \.rawValue) { format in
                Button(format.label + "…") { FolioDocuments.save(id, format: format, in: store) }
            }
        }
    }

    struct FolioFileProgress: View {
        @ObservedObject var store: AvenStore

        var body: some View {
            if let activity = store.folioFileActivity {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(activity == .importing ? "Importing…" : "Exporting…").font(.caption).lineLimit(1)
                    Button("Cancel") {
                        FolioDocuments.cancel(in: store)
                    }.controlSize(.small).accessibilityLabel("Cancel Folio file operation")
                }
            }
        }
    }
#endif
