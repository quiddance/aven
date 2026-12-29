import Foundation

#if canImport(Combine)
    import Combine

    extension LocalFolioLibrary: ObservableObject {}
#endif

/// The only writer for a workspace's local documents, shared by regular windows.
/// Local saves never publish, enter history or pass through workspace serialization.
@MainActor
package final class LocalFolioLibrary {
    package typealias Entry = FolioFile
    private let files: FolioFiles
    package var directory: URL { files.directory }
    #if canImport(Combine)
        @Published
    #endif
    package private(set) var recoveries = [FolioFiles.Recovery]()
    #if canImport(Combine)
        @Published
    #endif
    package private(set) var entries = [Entry]()
    #if canImport(Combine)
        @Published
    #endif
    package private(set) var trash = [Entry]()
    private var generations = [UUID: UUID]()
    #if canImport(Combine)
        @Published
    #endif
    package private(set) var failure: String?
    #if canImport(Combine)
        @Published
    #endif
    package private(set) var unsaved = Set<UUID>()
    private var loaded = false

    package init(workspace: URL, accepts: @escaping (Data) -> Bool) {
        files = FolioFiles(directory: workspace.appendingPathExtension("folios"), accepts: accepts)
    }

    package func recentColors(recording rgb: Int? = nil) -> [Int] {
        (try? files.palette(recording: rgb)) ?? []
    }

    package func load() {
        guard !loaded else { return }
        do {
            let result = try files.load()
            entries = result.entries
            trash = result.trash
            recoveries = result.recoveries
            failure = result.unreadable ? "Some Folios or media couldn’t be read. The original files were kept." : nil
            loaded = true
        } catch {
            failure = "Couldn’t open Folios. " + error.localizedDescription
        }
    }

    package func recover(_ id: UUID) throws -> UUID {
        guard let candidate = recoveries.first(where: { $0.id == id }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let copy = try files.recover(candidate)
        entries.insert(copy, at: 0)
        recoveries.removeAll { $0.id == id }
        return copy.id
    }

    package func mediaDirectory(_ id: UUID) -> URL {
        files.mediaDirectory(id)
    }

    package func entry(_ id: UUID) -> Entry? { entries.first { $0.id == id } }

    // Editors and confirmation dialogs from a previous visit must expire even
    // when the restored drawing has exactly the same bytes.
    package func generation(_ id: UUID) -> UUID { generations[id] ?? id }

    nonisolated package static var sharingJournal: String { FolioFiles.sharingJournal }

    package func needsSharingClient(_ entry: Entry) throws -> Bool {
        try files.needsSharingClient(entry)
    }

    package func duplicate(_ id: UUID) throws -> UUID {
        guard let source = entry(id) else { throw CocoaError(.fileReadNoSuchFile) }
        let copy = try files.duplicate(source)
        entries.insert(copy, at: 0)
        return copy.id
    }

    package func moveToTrash(_ id: UUID) throws {
        guard let current = entry(id) else { throw CocoaError(.fileReadNoSuchFile) }
        if unsaved.contains(id) {
            try write(current)
            unsaved.remove(id)
        }
        try files.moveToTrash(id)
        generations[id] = UUID()
        entries.removeAll { $0.id == id }
        recoveries.removeAll { $0.id == id }
        trash.insert(current, at: 0)
    }

    package func restore(_ id: UUID) throws {
        guard let item = trash.first(where: { $0.id == id }) else { throw CocoaError(.fileReadNoSuchFile) }
        let intact = try files.restore(id)
        generations[id] = UUID()
        trash.removeAll { $0.id == id }
        entries.insert(item, at: 0)
        if !intact {
            failure = "Some media is missing from this Folio."
            if let recovery = files.recovery(id, excluding: entries + trash) { recoveries.insert(recovery, at: 0) }
        }
    }

    package func deletePermanently(_ id: UUID, generation: UUID, isShared: () throws -> Bool) throws {
        guard self.generation(id) == generation, trash.contains(where: { $0.id == id }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        guard try !isShared() else { throw CocoaError(.fileWriteNoPermission) }
        let complete = try files.deletePermanently(id)
        generations[id] = nil
        trash.removeAll { $0.id == id }
        if !complete { failure = "Folio deleted. Aven will retry removing its local files on relaunch." }
    }

    package func create(drawing: Data) throws -> UUID {
        load()
        guard loaded, !drawing.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let entry = Entry(drawing: drawing)
        try files.save(entry)
        entries.insert(entry, at: 0)
        return entry.id
    }

    package func importCopy(
        title: String, drawing: Data, media: [String: Data], canCommit: () -> Bool = { true }
    ) async throws -> UUID {
        load()
        guard loaded else { throw CocoaError(.fileWriteUnknown) }
        let entry = try await files.importCopy(title: title, drawing: drawing, media: media, canCommit: canCommit)
        entries.insert(entry, at: 0)
        return entry.id
    }

    /// Persist a lazy migration only when an older document first needs stable IDs.
    package func persistIDs(_ id: UUID) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }), !unsaved.contains(id) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var entry = entries[index]
        guard entry.objectIDs == nil else { return }
        entry.objectIDs = FolioObjectIDs().reconciled(with: entry.drawing)
        try write(entry)
        entries[index] = entry
    }

    package func update(_ id: UUID, title: String? = nil, drawing: Data? = nil, objectIDs: FolioObjectIDs? = nil) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var entry = entries[index]
        if let title { entry.title = title }
        if let drawing {
            entry.objectIDs = (objectIDs ?? entry.objectIDs)?.reconciled(with: drawing)
            entry.drawing = drawing
        }
        entry.modified = Date()
        entries[index] = entry
        save(entry)
    }

    /// Remote replacements only become visible after the durable save succeeds.
    package func installShared(_ id: UUID, title: String, drawing: Data, objectIDs: FolioObjectIDs?) throws {
        guard let index = entries.firstIndex(where: { $0.id == id }), !unsaved.contains(id) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var next = entries[index]
        next.title = title
        next.drawing = drawing
        next.objectIDs = objectIDs?.reconciled(with: drawing)
        next.modified = Date()
        try write(next)
        entries[index] = next
    }

    private func write(_ entry: Entry) throws {
        if try files.save(entry), recoveries.contains(where: { $0.id == entry.id }) {
            recoveries.removeAll { $0.id == entry.id }
        }
    }

    package func retry(_ id: UUID) -> Bool {
        if unsaved.contains(id), let current = entry(id) { save(current) }
        return !unsaved.contains(id)
    }

    private func save(_ entry: Entry) {
        do {
            try write(entry)
            unsaved.remove(entry.id)
        } catch {
            // Keep the in-memory revision for retry, even if the editor is dismissed.
            unsaved.insert(entry.id)
        }
    }

    package func confirmQuit(
        ask: @escaping FolioQuit.Ask, checkPages: @escaping FolioQuit.CheckPages, completion: @escaping (Bool) -> Void
    ) {
        FolioQuit.confirm(
            pending: { [self] () -> [UUID: Entry] in
                guard !unsaved.isEmpty else { return [:] }
                return Dictionary(uniqueKeysWithValues: entries.filter { unsaved.contains($0.id) }.map { ($0.id, $0) })
            },
            save: { [self] id in
                if let current = entry(id) { save(current) }
            },
            ask: ask, checkPages: checkPages, completion: completion)
    }
}
