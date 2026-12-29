import Foundation

#if os(Windows)
    import WinSDK
    // WinSDK also exports the Windows RPC UUID.
    // swiftlint:disable:next duplicate_imports
    import struct Foundation.UUID
#elseif canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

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
    private var removed = [UUID: Revision]()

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

    nonisolated package static let sharingJournal = "sharing.sealed"

    nonisolated package static func isDocument(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == "folio"
    }

    // A local-only build cannot distinguish a stopped share from an active
    // publication in the sealed journal. Preserve possible owner records.
    package func needsSharingClient(_ entry: FolioFile) throws -> Bool {
        guard entry.objectIDs != nil else { return false }
        try folder(directory)
        return try !absent(directory.appendingPathComponent(Self.sharingJournal))
    }

    // The desktop picker reads on open and writes only on explicit color changes.
    // Keep unknown preference files intact. A failure must never block a document save.
    package func palette(recording rgb: Int?) throws -> [Int] {
        try folder(directory)
        let url = directory.appendingPathComponent("recent-colors.json")
        var palette = FolioPalette([])
        if try !absent(url) {
            try regular(url)
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let bytes = try handle.read(upToCount: 257), bytes.count <= 256 else { throw Failure.invalid }
            palette = FolioPalette(try JSONDecoder().decode([Int].self, from: bytes))
        }
        if let rgb {
            palette = palette.recording(rgb)
            try write(JSONEncoder().encode(palette.colors), url)
        }
        return palette.colors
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

    nonisolated static func assetName(_ name: String) -> Bool {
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

    package func recovery(_ id: UUID, excluding copies: [FolioFile]) -> Recovery? {
        guard let (entry, _) = try? previous(id) else { return nil }
        let candidate = Recovery(entry: entry, incompatible: false)
        return copies.contains { $0.recoveredFrom == candidate.source } ? nil : candidate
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

    package func load() throws -> (entries: [FolioFile], recoveries: [Recovery], trash: [FolioFile], unreadable: Bool) {
        do {
            try folder(directory)
        } catch CocoaError.fileReadNoSuchFile {
            return ([], [], [], false)
        }
        let urls = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var ids = Set<UUID>()
        var hidden = Set<UUID>()
        var mediaIDs = Set<UUID>()
        var unreadable = false
        for url in urls where ["folio", "recovery", "media", "trashed", "purging"].contains(url.pathExtension) {
            let stem = url.deletingPathExtension().lastPathComponent
            if let id = UUID(uuidString: stem), id.uuidString == stem {
                if ["trashed", "purging"].contains(url.pathExtension) {
                    hidden.insert(id)
                } else if url.pathExtension == "media" {
                    mediaIDs.insert(id)
                } else {
                    ids.insert(id)
                }
            } else if url.pathExtension == "folio" {
                unreadable = true
            }
        }
        var trash = [FolioFile]()
        for id in hidden {
            do {
                // A trashed Folio's backup must never be offered as a damaged original.
                guard try absent(primary(id)) else { throw Failure.changed }
                if try !absent(purging(id)) {
                    try finishDeletion(id)
                } else {
                    let (entry, revision) = try decode(trashed(id), id: id)
                    removed[id] = revision
                    trash.append(entry)
                }
            } catch { unreadable = true }
        }
        ids.subtract(hidden)
        for id in mediaIDs.subtracting(hidden) { finishInterruptedCopy(id, committed: ids.contains(id)) }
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
        let restored = Set((entries + trash).compactMap(\.recoveredFrom))
        return (
            entries.sorted { $0.modified > $1.modified },
            recoveries.filter { !restored.contains($0.source) }.sorted { $0.entry.modified > $1.entry.modified },
            trash.sorted { $0.modified > $1.modified }, unreadable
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
        return try commit(entry, revision: revision, staged: false)
    }

    private func commit(_ entry: FolioFile, revision: Revision, staged: Bool) throws -> Bool {
        try folder(directory, create: true)
        let url = primary(entry.id)
        guard try absent(trashed(entry.id)), try absent(purging(entry.id)) else { throw Failure.changed }
        let intact = try staged || complete(revision, id: entry.id)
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
                        try Self.removeSingleItem(file)
                    } catch { return }
                }
            }
        }
        try? Self.removeSingleItem(marker)
    }

    package func recover(_ candidate: Recovery) throws -> FolioFile {
        try folder(directory)
        let (old, revision) = try previous(candidate.id)
        guard old == candidate.entry else { throw Failure.changed }
        var copy = FolioFile(drawing: old.drawing, title: old.name + " (Recovered)")
        copy.recoveredFrom = candidate.source
        return try copyAssets(revision.assets, from: backup(old.id), to: copy)
    }

    package func duplicate(_ entry: FolioFile) throws -> FolioFile {
        try folder(directory)
        guard let old = committed[entry.id], try read(primary(entry.id)) == old.bytes else { throw Failure.changed }
        // Copy the latest in-memory drawing, even after a failed save. Rust handles are
        // scoped to one drawing. Publication IDs are generated afresh on first share.
        let copy = FolioFile(drawing: entry.drawing, title: entry.name + " (Copy)")
        return try copyAssets(assets(entry), from: mediaDirectory(entry.id), to: copy)
    }

    private func copyAssets(_ names: Set<String>, from source: URL, to copy: FolioFile) throws -> FolioFile {
        if !names.isEmpty { try folder(source) }
        let target = try beginCopy(copy, names: names)
        defer { endCopy(copy, names: names) }
        for name in names {
            let asset = source.appendingPathComponent(name)
            try regular(asset)
            try files.copyItem(at: asset, to: target.appendingPathComponent(name))
        }
        try save(copy)
        return copy
    }

    /// Imported pages have fresh document identity and no publication state.
    /// Explicit omissions retain their frames but never create empty files.
    package func importCopy(
        title: String, drawing: Data, media: [String: Data], canCommit: () -> Bool = { true }
    ) async throws -> FolioFile {
        let copy = FolioFile(drawing: drawing, title: title)
        let names = Set(media.keys)
        let revision = Revision(bytes: try JSONEncoder().encode(copy), assets: try assets(copy))
        guard names.isSubset(of: revision.assets) else { throw Failure.invalid }
        try folder(directory, create: true)
        let target = try beginCopy(copy, names: names)
        defer { endCopy(copy, names: names) }
        try await Self.stageMedia(media, at: target)
        try Task.checkCancellation()
        guard canCommit() else { throw CocoaError(.fileWriteNoPermission) }
        if !names.isEmpty { try folder(target) }
        _ = try commit(copy, revision: revision, staged: true)
        return copy
    }

    // The marker owns this new directory until the main actor commits its
    // document. No other editor can see or mutate the copy while we await.
    nonisolated private static func stageMedia(_ media: [String: Data], at target: URL) async throws {
        for (name, bytes) in media {
            try Task.checkCancellation()
            guard !bytes.isEmpty else { throw Failure.invalid }
            try bytes.write(to: target.appendingPathComponent(name), options: .withoutOverwriting)
        }
    }

    private func beginCopy(_ copy: FolioFile, names: Set<String>) throws -> URL {
        let target = mediaDirectory(copy.id)
        guard !names.isEmpty else { return target }
        try files.createDirectory(
            at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try write(JSONEncoder().encode(names), target.appendingPathComponent(".recovering"))
            return target
        } catch {
            try? Self.removeSingleItem(target, directory: true)
            throw error
        }
    }

    private func endCopy(_ copy: FolioFile, names: Set<String>) {
        guard !names.isEmpty else { return }
        let saved = committed[copy.id] != nil
        finishInterruptedCopy(copy.id, committed: saved)
        if !saved { try? Self.removeSingleItem(mediaDirectory(copy.id), directory: true) }
    }

    private func trashed(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".trashed") }
    private func purging(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".purging") }

    private func absent(_ url: URL) throws -> Bool {
        do {
            _ = try files.attributesOfItem(atPath: url.path)
            return false
        } catch CocoaError.fileReadNoSuchFile { return true }
    }

    // A same-directory rename commits each transition. Media and recovery files
    // stay in place until the owner explicitly confirms permanent deletion.
    package func moveToTrash(_ id: UUID) throws {
        try folder(directory)
        guard let revision = committed[id], try read(primary(id)) == revision.bytes,
            try absent(trashed(id)), try absent(purging(id))
        else { throw Failure.changed }
        try files.moveItem(at: primary(id), to: trashed(id))
        removed[id] = committed.removeValue(forKey: id)
    }

    package func restore(_ id: UUID) throws -> Bool {
        try folder(directory)
        guard let revision = removed[id] else { throw Failure.changed }
        let intact = try complete(revision, id: id)
        guard try absent(primary(id)), try absent(purging(id)), try read(trashed(id)) == revision.bytes else {
            throw Failure.changed
        }
        try files.moveItem(at: trashed(id), to: primary(id))
        committed[id] = removed.removeValue(forKey: id)
        return intact
    }

    private func deletionFiles(_ id: UUID) throws -> [URL] {
        var targets = [URL]()
        for root in [mediaDirectory(id), backup(id)] {
            if try absent(root) { continue }
            try folder(root)
            for file in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                let name = file.lastPathComponent
                let known = root == backup(id) ? ["previous.json", ".copying"] : [".recovering"]
                guard Self.assetName(name) || known.contains(name) else { throw Failure.invalid }
                try regular(file)
                targets.append(file)
            }
        }
        return targets
    }

    /// After the rename a failure only leaves cleanup pending. Never restore a
    /// half-deleted drawing, or remove unexpected contents recursively.
    package func deletePermanently(_ id: UUID) throws -> Bool {
        try folder(directory)
        guard let revision = removed[id] else { throw Failure.changed }
        // Enumeration can take time. Verify the confirmed revision immediately before renaming it.
        _ = try deletionFiles(id)
        guard try absent(primary(id)), try absent(purging(id)), try read(trashed(id)) == revision.bytes else {
            throw Failure.changed
        }
        try files.moveItem(at: trashed(id), to: purging(id))
        removed[id] = nil
        do {
            try finishDeletion(id)
            return true
        } catch { return false }
    }

    // FileManager.removeItem recursively removes directories. Let the OS reject
    // a nonempty directory atomically, including an arrival after enumeration.
    static func removeSingleItem(_ url: URL, directory: Bool = false) throws {
        #if os(Windows)
            let removed = url.path.withCString(encodedAs: UTF16.self) {
                directory ? RemoveDirectoryW($0) : DeleteFileW($0)
            }
        #else
            let removed = url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return false }
                return directory ? rmdir(path) == 0 : unlink(path) == 0
            }
        #endif
        guard removed else { throw CocoaError(.fileWriteUnknown) }
    }

    private func finishDeletion(_ id: UUID) throws {
        guard try absent(primary(id)), try absent(trashed(id)) else { throw Failure.changed }
        _ = try decode(purging(id), id: id)
        for file in try deletionFiles(id) { try Self.removeSingleItem(file) }
        for root in [mediaDirectory(id), backup(id)] where try !absent(root) {
            try folder(root)
            try Self.removeSingleItem(root, directory: true)
        }
        try Self.removeSingleItem(purging(id))
    }
}
