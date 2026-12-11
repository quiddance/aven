import Foundation

actor DownloadCatalog {
    private let ordinary: DownloadIndex
    private var protectedProfiles = Set<UUID>()
    private var opened = [UUID: DownloadIndex]()
    private var opening = [UUID: UUID]()

    init(url: URL?) throws { ordinary = try DownloadIndex(url: url) }

    func protect(_ profiles: Set<UUID>) { protectedProfiles.formUnion(profiles) }
    func unprotectLegacy(_ profile: UUID) { protectedProfiles.remove(profile) }

    func open(_ profile: UUID, at url: URL) async throws {
        guard protectedProfiles.contains(profile), opened[profile] == nil, opening[profile] == nil else {
            throw SpaceStorageError.unsafePath
        }
        let ticket = UUID()
        opening[profile] = ticket
        defer { if opening[profile] == ticket { opening[profile] = nil } }
        let index = try DownloadIndex(url: url)
        do {
            let records = try await ordinary.records(profile: profile)
            try await index.upsert(records)
            try await ordinary.erase(profile: profile)
            guard opening[profile] == ticket else { throw CancellationError() }
            opened[profile] = index
            opening[profile] = nil
        } catch {
            if opening[profile] == ticket { opening[profile] = nil }
            await index.close(); throw error
        }
    }

    func close(_ profile: UUID) async {
        opening[profile] = nil
        let index = opened.removeValue(forKey: profile)
        await index?.close()
    }

    func remountFiles(_ profile: UUID, directory: URL) async throws {
        guard let index = opened[profile] else { throw SpaceStorageError.unavailable }
        try await index.remountFiles(profile, directory: directory)
    }

    func release(_ profile: UUID, at url: URL) async throws {
        await close(profile)
        let index = try DownloadIndex(url: url)
        do {
            try await ordinary.upsert(index.records(profile: profile))
            await index.close()
            protectedProfiles.remove(profile)
        } catch { await index.close(); throw error }
    }

    func upsert(_ records: [DownloadRecord]) async throws {
        let groups = Dictionary(grouping: records, by: \.profile)
        for (profile, records) in groups {
            if protectedProfiles.contains(profile) {
                try await opened[profile]?.upsert(records)
            } else {
                try await ordinary.upsert(records)
            }
        }
    }

    func remove(_ id: String) async throws {
        try await ordinary.remove(id)
        for index in opened.values { try await index.remove(id) }
    }

    func search(
        _ filter: DownloadFilter, before: DownloadRecord? = nil, limit: Int = DownloadIndex.pageSize,
        excluding profiles: Set<UUID> = []
    ) async throws -> [DownloadRecord] {
        var result = try await ordinary.search(
            filter, before: before, limit: limit, excluding: profiles.union(protectedProfiles))
        for (profile, index) in opened where !profiles.contains(profile) {
            result += try await index.search(filter, before: before, limit: limit, excluding: profiles)
        }
        return Array(result.sorted { $0.started == $1.started ? $0.id > $1.id : $0.started > $1.started }.prefix(limit))
    }

    func recent(excluding profiles: Set<UUID> = []) async throws -> [DownloadRecord] {
        var result = try await ordinary.recent(excluding: profiles.union(protectedProfiles))
        for (profile, index) in opened where !profiles.contains(profile) { result += try await index.recent() }
        return Array(result.sorted { $0.started == $1.started ? $0.id < $1.id : $0.started < $1.started }.suffix(5))
    }

    func record(_ id: String) async throws -> DownloadRecord? {
        if let record = try await ordinary.record(id), !protectedProfiles.contains(record.profile) { return record }
        for index in opened.values { if let record = try await index.record(id) { return record } }
        return nil
    }

    func directories() async throws -> [String] {
        var result = try await ordinary.directories()
        for index in opened.values { result += try await index.directories() }
        return result
    }

    func reconcile() async throws {
        try await ordinary.reconcile()
        for index in opened.values { try await index.reconcile() }
    }
}
