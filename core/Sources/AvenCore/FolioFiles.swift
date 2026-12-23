import Foundation

/// The workspace envelope is independent of the Rust page and drawing versions.
package struct FolioFile: Codable, Identifiable, Equatable {
    package let id: UUID
    package var title: String
    package var drawing: Data
    package var modified: Date
    package var version = 1
    package var objectIDs: FolioObjectIDs?
    struct Source: Codable, Hashable {
        let id: UUID
        let modified: Date
    }
    var recoveredFrom: Source?

    package init(drawing: Data, title: String = "") {
        id = UUID()
        self.drawing = drawing
        self.title = title
        modified = Date()
    }

    package var name: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Folio" : trimmed
    }
}

/// One writer per workspace. The host supplies the same Rust reader as its editor.
@MainActor
package final class FolioFiles {
    package struct Recovery: Identifiable {
        package let entry: FolioFile
        package var id: UUID { entry.id }
        package let incompatible: Bool
        fileprivate var source: FolioFile.Source { .init(id: id, modified: entry.modified) }
    }

    private struct Page: Decodable {
        struct Media: Decodable {
            let kind: String
            let source: String
        }
        let version: Int
        let media: [String: Media]?
    }

    private struct Revision {
        let bytes: Data
        let assets: Set<String>
    }

    private enum Failure: Error { case incompatible, invalid, changed }
    private let files = FileManager.default
    package let directory: URL
    private let accepts: (Data) -> Bool
    private let write: (Data, URL) throws -> Void
    private var committed = [UUID: Revision]()

    package init(
        directory: URL, accepts: @escaping (Data) -> Bool,
        write: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }
    ) {
        self.directory = directory
        self.accepts = accepts
        self.write = write
    }

    private func primary(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".folio")
    }

    package func mediaDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".media", isDirectory: true)
    }

    private func backup(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".recovery", isDirectory: true)
    }

    private func folder(_ url: URL, create: Bool = false) throws {
        if create {
            try files.createDirectory(
                at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        // URL resource values may be cached across a failed save and its retry.
        guard try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw Failure.invalid
        }
    }

    private func regular(_ url: URL) throws {
        guard try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular else {
            throw Failure.invalid
        }
    }

    private func read(_ url: URL) throws -> Data {
        try regular(url)
        return try Data(contentsOf: url)
    }

    private func assets(_ entry: FolioFile) throws -> Set<String> {
        guard entry.version == 1 else { throw Failure.incompatible }
        let page = try JSONDecoder().decode(Page.self, from: entry.drawing)
        guard (1...3).contains(page.version) else { throw Failure.incompatible }
        guard accepts(entry.drawing) else { throw Failure.invalid }
        var names = Set<String>()
        for item in page.media?.values ?? [:].values where ["image", "video", "audio", "page"].contains(item.kind) {
            guard Self.assetName(item.source) else { throw Failure.invalid }
            names.insert(item.source)
        }
        return names
    }

    private static func assetName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2 && UUID(uuidString: String(parts[0])) != nil && (1...12).contains(parts[1].count)
            && parts[1].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private func decode(_ url: URL, id: UUID) throws -> (FolioFile, Revision) {
        let bytes = try read(url)
        let entry = try JSONDecoder().decode(FolioFile.self, from: bytes)
        guard entry.id == id else { throw Failure.invalid }
        return (entry, Revision(bytes: bytes, assets: try assets(entry)))
    }

    private func previous(_ id: UUID) throws -> (FolioFile, Revision) {
        let root = backup(id)
        try folder(root)
        let (entry, revision) = try decode(root.appendingPathComponent("previous.json"), id: id)
        for name in revision.assets { try regular(root.appendingPathComponent(name)) }
        prune(root, keeping: revision.assets)
        return (entry, revision)
    }

    private func complete(_ revision: Revision, id: UUID) throws -> Bool {
        guard !revision.assets.isEmpty else { return true }
        let media = mediaDirectory(id)
        do {
            try folder(media)
            for name in revision.assets { try regular(media.appendingPathComponent(name)) }
            return true
        } catch CocoaError.fileReadNoSuchFile {
            return false
        }
    }

    package func load() throws -> (entries: [FolioFile], recoveries: [Recovery], unreadable: Bool) {
        do {
            try folder(directory)
        } catch CocoaError.fileReadNoSuchFile {
            return ([], [], false)
        }
        let urls = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var ids = Set<UUID>()
        var mediaIDs = Set<UUID>()
        var unreadable = false
        for url in urls where ["folio", "recovery", "media"].contains(url.pathExtension) {
            let stem = url.deletingPathExtension().lastPathComponent
            if let id = UUID(uuidString: stem), id.uuidString == stem {
                if url.pathExtension == "media" {
                    mediaIDs.insert(id)
                } else {
                    ids.insert(id)
                }
            } else if url.pathExtension == "folio" {
                unreadable = true
            }
        }
        for id in mediaIDs { finishInterruptedCopy(id, committed: ids.contains(id)) }
        var entries = [FolioFile]()
        var recoveries = [Recovery]()
        for id in ids {
            do {
                let (entry, revision) = try decode(primary(id), id: id)
                entries.append(entry)
                committed[id] = revision
                // A missing image must not hide the rest of an otherwise readable drawing.
                guard try complete(revision, id: id) else { throw Failure.invalid }
                // A crash before replacing the manifest can leave unused staged assets.
                let root = backup(id)
                if (try? folder(root)) != nil,
                    let contents = try? files.contentsOfDirectory(atPath: root.path),
                    contents.contains(where: { $0 != "previous.json" })
                {
                    _ = try? previous(id)
                }
            } catch {
                if let (entry, _) = try? previous(id) {
                    recoveries.append(Recovery(entry: entry, incompatible: error as? Failure == .incompatible))
                } else {
                    unreadable = true
                }
            }
        }
        let restored = Set(entries.compactMap(\.recoveredFrom))
        return (
            entries.sorted { $0.modified > $1.modified },
            recoveries.filter { !restored.contains($0.source) }.sorted { $0.entry.modified > $1.entry.modified },
            unreadable
        )
    }

    // Asset names are immutable. Never clean the live media directory, which undo may still reference.
    private func prune(_ root: URL, keeping names: Set<String>) {
        guard let contents = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for url in contents {
            let name = url.lastPathComponent
            guard name == ".copying" || (Self.assetName(name) && !names.contains(name)),
                (try? regular(url)) != nil
            else { continue }
            try? files.removeItem(at: url)
        }
    }

    private func protect(_ revision: Revision, id: UUID) throws {
        let root = backup(id)
        try folder(root, create: true)
        let staging = root.appendingPathComponent(".copying")
        for name in revision.assets {
            let destination = root.appendingPathComponent(name)
            if files.fileExists(atPath: destination.path) {
                try regular(destination)
                continue
            }
            let media = mediaDirectory(id)
            try folder(media)
            let source = media.appendingPathComponent(name)
            try regular(source)
            if files.fileExists(atPath: staging.path) {
                try regular(staging)
                try files.removeItem(at: staging)
            }
            defer { try? files.removeItem(at: staging) }
            try files.copyItem(at: source, to: staging)
            try files.moveItem(at: staging, to: destination)
        }
        try write(revision.bytes, root.appendingPathComponent("previous.json"))
        prune(root, keeping: revision.assets)
    }

    /// Returns true when the saved revision has all its local media.
    @discardableResult
    package func save(_ entry: FolioFile) throws -> Bool {
        let revision = Revision(bytes: try JSONEncoder().encode(entry), assets: try assets(entry))
        try folder(directory, create: true)
        let url = primary(entry.id)
        let intact = try complete(revision, id: entry.id)
        if let old = committed[entry.id] {
            // Never promote unknown bytes or overwrite an externally replaced original.
            guard try read(url) == old.bytes else { throw Failure.changed }
            // Allow a damaged drawing to be repaired without promoting it over a usable backup.
            if try complete(old, id: entry.id) { try protect(old, id: entry.id) }
            // Staging large local videos can take time. Recheck before replacing the original.
            guard try read(url) == old.bytes else { throw Failure.changed }
        } else if files.fileExists(atPath: url.path) {
            throw Failure.changed
        }
        try write(revision.bytes, url)
        committed[entry.id] = revision
        return intact
    }

    // A recovery is committed by the new .folio file. Its unique media directory
    // carries a list of staged files until that point. Leave unknown files alone.
    private func finishInterruptedCopy(_ id: UUID, committed: Bool) {
        let target = mediaDirectory(id)
        let marker = target.appendingPathComponent(".recovering")
        guard (try? folder(target)) != nil, let data = try? read(marker),
            let names = try? JSONDecoder().decode(Set<String>.self, from: data),
            names.allSatisfy(Self.assetName)
        else { return }
        if !committed {
            for name in names {
                let file = target.appendingPathComponent(name)
                if (try? regular(file)) != nil {
                    do {
                        try files.removeItem(at: file)
                    } catch { return }
                }
            }
        }
        try? files.removeItem(at: marker)
    }

    package func recover(_ candidate: Recovery) throws -> FolioFile {
        try folder(directory)
        let (old, revision) = try previous(candidate.id)
        guard old == candidate.entry else { throw Failure.changed }
        var copy = FolioFile(drawing: old.drawing, title: old.name + " (Recovered)")
        copy.recoveredFrom = candidate.source
        let names = revision.assets
        let target = mediaDirectory(copy.id)
        let marker = target.appendingPathComponent(".recovering")
        if !names.isEmpty {
            try files.createDirectory(
                at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        do {
            if !names.isEmpty { try write(JSONEncoder().encode(names), marker) }
            for name in names {
                try files.copyItem(
                    at: backup(old.id).appendingPathComponent(name), to: target.appendingPathComponent(name))
            }
            try save(copy)
            if !names.isEmpty { try? files.removeItem(at: marker) }
            return copy
        } catch {
            if !names.isEmpty { try? files.removeItem(at: target) }
            throw error
        }
    }
}
