import AvenCore
import Combine
import Foundation

/// The only writer for a workspace's local documents, shared by regular windows.
/// Local saves never publish, enter history or pass through workspace serialization.
@MainActor
package final class FolioLibrary: ObservableObject {
    package struct Entry: Codable, Identifiable, Equatable {
        package let id: UUID
        package var title: String
        package var drawing: Data
        var modified: Date
        var version = 1
        package var objectIDs: FolioObjectIDs?

        package var name: String {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Untitled Folio" : trimmed
        }
    }

    package let directory: URL
    @Published package private(set) var entries = [Entry]()
    @Published package private(set) var failure: String?
    @Published package private(set) var unsaved = Set<UUID>()
    private var loaded = false

    init(workspace: URL) {
        directory = workspace.appendingPathExtension("folios")
    }

    package func load() {
        guard !loaded else { return }
        do {
            guard FileManager.default.fileExists(atPath: directory.path) else {
                loaded = true
                return
            }
            let files = try FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            var valid = [Entry]()
            for url in files where url.pathExtension == "folio" {
                do {
                    let flags = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard flags.isRegularFile == true, flags.isSymbolicLink != true else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: url))
                    guard entry.version == 1, file(entry.id).lastPathComponent == url.lastPathComponent,
                        !entry.drawing.isEmpty
                    else { throw CocoaError(.fileReadCorruptFile) }
                    valid.append(entry)
                } catch {
                    failure = "Some Folios could not be read. The original files were preserved."
                }
            }
            entries = valid.sorted { $0.modified > $1.modified }
            loaded = true
        } catch {
            failure = "Couldn’t open Folios. " + error.localizedDescription
        }
    }

    package func mediaDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".media", isDirectory: true)
    }

    private func file(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("folio")
    }

    package func entry(_ id: UUID) -> Entry? { entries.first { $0.id == id } }

    package func create(drawing: Data) throws -> UUID {
        load()
        guard loaded, !drawing.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let entry = Entry(id: UUID(), title: "", drawing: drawing, modified: Date())
        try write(entry)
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

    private func write(_ entry: Entry) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(entry).write(to: file(entry.id), options: .atomic)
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
