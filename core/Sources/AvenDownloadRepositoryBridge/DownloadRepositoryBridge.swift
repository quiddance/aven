import AvenCore
import AvenDownloadRepository
import AvenDownloadRepositoryABI
import Foundation

private enum Status: Int32, Error {
    case ok, invalid, storage, busy

    init(_ failure: Error) {
        switch failure {
        case let status as Status: self = status
        case DownloadRepository.Failure.invalidRecord: self = .invalid
        case DownloadRepository.Failure.sqlite(let code): self = code == 5 || code == 6 ? .busy : .storage
        default: self = .storage
        }
    }
}

private let paused: UInt32 = 1 << 0
private let canResume: UInt32 = 1 << 1
private let blocked: UInt32 = 1 << 2
private let batchLimit = 256

private func boundedText(_ pointer: UnsafePointer<CChar>?, limit: Int = 8192) -> String? {
    guard let pointer else { return nil }
    for index in 0...limit where pointer[index] == 0 {
        return String(validatingCString: pointer)
    }
    return nil
}

private func uuid(_ value: UnsafePointer<CChar>?) -> UUID? {
    boundedText(value, limit: 36).flatMap(UUID.init(uuidString:))
}

private func isFileName(_ name: String) -> Bool {
    !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
        && !name.utf8.contains(0)
}

private func sourceURL(_ value: String) -> URL? {
    guard let url = URL(string: value),
        let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
        url.host?.isEmpty == false, url.user == nil, url.password == nil
    else { return nil }
    return url
}

private func date(_ seconds: Double) -> Date? {
    guard seconds.isFinite, (0...253_402_300_799).contains(seconds) else { return nil }
    return Date(timeIntervalSince1970: seconds)
}

private func repository(_ handle: UnsafeMutableRawPointer?) throws -> DownloadRepository {
    guard let handle else { throw Status.invalid }
    return Unmanaged<DownloadRepository>.fromOpaque(handle).takeUnretainedValue()
}

@c(aven_download_repository_version)
public func downloadRepositoryVersion() -> UInt32 { 1 }

@c(aven_download_repository_open)
public func openDownloadRepository(
    _ path: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?
) -> UnsafeMutableRawPointer? {
    do {
        guard let path = boundedText(path), DownloadRepository.isAbsolutePath(path) else { throw Status.invalid }
        let owner = try DownloadRepository(url: URL(fileURLWithPath: path))
        status?.pointee = Status.ok.rawValue
        return Unmanaged.passRetained(owner).toOpaque()
    } catch {
        status?.pointee = Status(error).rawValue
        return nil
    }
}

@c(aven_download_repository_close)
public func closeDownloadRepository(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DownloadRepository>.fromOpaque(handle).release() }
}

private func entry(_ row: AvenDownloadRepositorySnapshot, in profile: UUID) throws -> DownloadRepository.Entry {
    guard let guid = uuid(row.guid), let name = boundedText(row.name, limit: 1024), isFileName(name),
        let path = boundedText(row.path), let source = boundedText(row.source),
        source.isEmpty || sourceURL(source) != nil,
        let mime = boundedText(row.mime, limit: 255),
        let kind = boundedText(row.kind, limit: 16).flatMap(DownloadKind.init),
        kind != .all, let started = date(row.started), let state = DownloadState(rawValue: Int(row.state)),
        row.received >= 0, row.total >= -1, row.speed >= 0, row.flags & ~(paused | canResume | blocked) == 0
    else { throw Status.invalid }
    let identity = boundedText(row.file_identity, limit: 1024)
    guard row.file_identity == nil || identity != nil else { throw Status.invalid }
    var record = DownloadRecord(
        id: guid.uuidString, profile: profile, name: name, path: path, source: source, mime: mime, state: state,
        started: started)
    record.received = row.received
    record.total = max(0, row.total)
    record.speed = state == .running ? row.speed : 0
    record.paused = state == .running && row.flags & paused != 0
    record.canResume = (state == .running || state == .interrupted) && row.flags & canResume != 0
    record.blocked = row.flags & blocked != 0
    return DownloadRepository.Entry(record, kind: kind, currentIdentity: identity)
}

@c(aven_download_repository_upsert)
public func upsertDownloadRepository(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?,
    _ rows: UnsafePointer<AvenDownloadRepositorySnapshot>?, _ count: UInt32
) -> Int32 {
    do {
        let owner = try repository(handle)
        guard let profile = uuid(profile), let rows, count > 0, count <= batchLimit else { throw Status.invalid }
        let input = UnsafeBufferPointer(start: rows, count: Int(count))
        try owner.upsert(input.map { try entry($0, in: profile) }, in: profile)
        return Status.ok.rawValue
    } catch { return Status(error).rawValue }
}

@c(aven_download_repository_remove)
public func removeDownloadRepositoryRecord(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ guid: UnsafePointer<CChar>?
) -> Int32 {
    do {
        let owner = try repository(handle)
        guard let profile = uuid(profile), let guid = uuid(guid) else { throw Status.invalid }
        try owner.remove(guid: guid, in: profile)
        return Status.ok.rawValue
    } catch { return Status(error).rawValue }
}

@c(aven_download_repository_check_completed_file)
public func checkCompletedDownloadFile(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ guid: UnsafePointer<CChar>?,
    _ path: UnsafePointer<CChar>?, _ observation: Int32, _ identity: UnsafePointer<CChar>?,
    _ canReveal: UnsafeMutablePointer<Int32>?
) -> Int32 {
    canReveal?.pointee = 0
    do {
        let owner = try repository(handle)
        guard let profile = uuid(profile), let guid = uuid(guid), let path = boundedText(path), let canReveal
        else { throw Status.invalid }
        let observedFile: DownloadRepository.FileObservation
        switch observation {
        case Int32(AVEN_DOWNLOAD_REPOSITORY_FILE_PRESENT.rawValue):
            guard let value = boundedText(identity, limit: 1024), !value.isEmpty else { throw Status.invalid }
            observedFile = .present(identity: value)
        case Int32(AVEN_DOWNLOAD_REPOSITORY_FILE_MISSING.rawValue) where identity == nil:
            observedFile = .missing
        case Int32(AVEN_DOWNLOAD_REPOSITORY_FILE_UNVERIFIED.rawValue) where identity == nil:
            observedFile = .unverified
        default:
            throw Status.invalid
        }
        canReveal.pointee =
            try owner.checkCompletedFile(guid: guid, in: profile, at: path, observation: observedFile) ? 1 : 0
        return Status.ok.rawValue
    } catch { return Status(error).rawValue }
}

public typealias DownloadRepositoryVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafePointer<CChar>, Double, Int64, Int64, Int64, Int32, UInt32
    ) -> Void

@c(aven_download_repository_visit)
public func visitDownloadRepository(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ query: UnsafePointer<CChar>?,
    _ kind: UnsafePointer<CChar>?, _ state: Int32, _ mediaOnly: Int32, _ beforeStarted: Double,
    _ beforeGUID: UnsafePointer<CChar>?, _ limit: Int32, _ context: UnsafeMutableRawPointer?,
    _ visitor: DownloadRepositoryVisitor?
) -> Int32 {
    do {
        let owner = try repository(handle)
        guard let profile = uuid(profile), let visitor, mediaOnly == 0 || mediaOnly == 1,
            (1...Int32(DownloadRepository.pageSize)).contains(limit),
            let query = query.map({ boundedText($0, limit: 512) }) ?? "",
            let kind = kind.map({ boundedText($0, limit: 16).flatMap(DownloadKind.init) }) ?? .all
        else { throw Status.invalid }
        var cursor: (id: String, started: Date)?
        if let beforeGUID {
            guard let guid = uuid(beforeGUID), let started = date(beforeStarted) else { throw Status.invalid }
            cursor = (profile.uuidString + ":" + guid.uuidString, started)
        }
        var filter = DownloadFilter()
        filter.profile = profile
        filter.mediaOnly = mediaOnly != 0
        filter.query = query
        filter.kind = kind
        if state != -1 {
            guard let state = DownloadState(rawValue: Int(state)) else { throw Status.invalid }
            filter.state = state
        }
        let prefix = profile.uuidString + ":"
        let rows = try owner.searchRows(filter, before: cursor, limit: Int(limit)).map { row in
            guard row.record.profile == profile, row.record.id.hasPrefix(prefix), isFileName(row.record.name),
                let guid = UUID(uuidString: String(row.record.id.dropFirst(prefix.count)))
            else { throw Status.storage }
            return (row.record, row.kind, guid)
        }
        for (record, kind, guid) in rows {
            visit(record, kind: kind, profile: profile, guid: guid, context: context, visitor: visitor)
        }
        return Status.ok.rawValue
    } catch { return Status(error).rawValue }
}

private func visit(
    _ record: DownloadRecord, kind: DownloadKind, profile: UUID, guid: UUID, context: UnsafeMutableRawPointer?,
    visitor: DownloadRepositoryVisitor
) {
    let host = sourceURL(record.source)?.host ?? ""
    let flags = (record.paused ? paused : 0) | (record.canResume ? canResume : 0) | (record.blocked ? blocked : 0)
    profile.uuidString.withCString { profile in
        guid.uuidString.withCString { guid in
            record.name.withCString { name in
                host.withCString { host in
                    kind.rawValue.withCString { kind in
                        visitor(
                            context, profile, guid, name, host, kind, record.started.timeIntervalSince1970,
                            record.received, record.total, record.speed, Int32(record.state.rawValue), flags)
                    }
                }
            }
        }
    }
}
