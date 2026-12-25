import AvenCore
import Combine
import Foundation

#if canImport(CAvenFolio)
    import CAvenFolio
#endif

/// The only writer for a workspace's local documents, shared by regular windows.
/// Local saves never publish, enter history or pass through workspace serialization.
@MainActor
package final class FolioLibrary: ObservableObject {
    package typealias Entry = FolioFile
    private let files: FolioFiles
    package var directory: URL { files.directory }
    @Published package private(set) var recoveries = [FolioFiles.Recovery]()
    @Published package private(set) var entries = [Entry]()
    @Published package private(set) var trash = [Entry]()
    private var generations = [UUID: UUID]()
    @Published package private(set) var failure: String?
    @Published package private(set) var unsaved = Set<UUID>()
    private var loaded = false

    init(workspace: URL) {
        files = FolioFiles(directory: workspace.appendingPathExtension("folios")) { data in
            #if canImport(CAvenFolio)
                guard !data.isEmpty,
                    let handle = data.withUnsafeBytes({
                        aven_folio_open($0.bindMemory(to: UInt8.self).baseAddress, $0.count)
                    })
                else { return false }
                aven_folio_close(handle)
                return true
            #else
                // Builds without the editor can only inspect the shared envelope.
                return true
            #endif
        }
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

    fileprivate func moveToTrash(_ id: UUID) throws {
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

extension AvenStore {
    package func trashFolio(_ id: UUID) throws {
        guard let folios, !isPrivate, !isSpaceLocked(space.id) else { throw CocoaError(.fileWriteNoPermission) }
        // First secure the current revision. A failed write leaves every pane open for retry.
        try folios.moveToTrash(id)
        if selectedFolioID == id { selectedFolioID = nil }
        regularWindows?.clearFolioSelection(id)
        let tabs = workspace.spaces.flatMap(\.tabs).filter { $0.folioID == id }
        for tab in tabs {
            // Other windows keep their own selection. Hand them the surviving
            // split pane before publishing the removal of their selected tab.
            if let windows = regularWindows, let location = workspace.tabLocation(tab.id),
                let split = workspace.spaces[location.space].split(containing: tab.id),
                let neighbor = split.tabIDs.first(where: { $0 != tab.id })
            {
                windows.replaceSelection(tab.id, with: neighbor, outside: self)
            }
            finishClosing(tab, refresh: false)
        }
        if !tabs.isEmpty {
            refreshWindowPages()
            persist(deferWrite: true)
        }
    }

    package static func folioSearch(_ query: String) -> String? {
        let parts = query.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let first = parts.first, ["folio", "folios"].contains(first.lowercased()) else { return nil }
        return parts.count == 1 ? "" : parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package func matchingFolios(_ query: String, split: Bool) -> [FolioLibrary.Entry] {
        guard let folios, !isPrivate, !isSpaceLocked(space.id) else { return [] }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard split || !text.isEmpty else { return [] }
        let search = Self.folioSearch(text) ?? text
        let visible = Set(visibleTabIDs.compactMap { tab($0)?.folioID })
        return folios.entries.filter { entry in
            (!split || !visible.contains(entry.id))
                && (search.isEmpty || entry.name.localizedCaseInsensitiveContains(search)
                    || entry.name.localizedCaseInsensitiveContains(text)
                    || "folio".localizedCaseInsensitiveContains(text))
        }
    }

    @discardableResult
    package func openFolio(_ id: UUID, split: Bool) -> Bool {
        guard !isPrivate, let entry = folios?.entry(id), !isSpaceLocked(space.id),
            !split || canAddSplit, let placeholder = URL(string: "about:blank")
        else { return false }
        let target: UUID
        if let existing = space.tabs.first(where: { $0.folioID == id && windowTabIDs?.contains($0.id) != false }) {
            target = existing.id
        } else {
            var tab = AvenTab(url: placeholder, title: entry.name)
            tab.folioID = id
            workspace.spaces[spaceIndex].tabs.append(tab)
            target = tab.id
        }
        librarySection = nil
        commandBarPresented = false
        if split { addTabToSplit(target) } else { selectTab(target) }
        return true
    }

    package func renameFolio(_ id: UUID, title: String) {
        guard let folios, !isPrivate else { return }
        folios.update(id, title: title)
        guard let name = folios.entry(id)?.name else { return }
        applyWorkspace { workspace in
            for i in workspace.spaces.indices {
                for j in workspace.spaces[i].tabs.indices where workspace.spaces[i].tabs[j].folioID == id {
                    workspace.spaces[i].tabs[j].title = name
                }
            }
        }
    }
}
