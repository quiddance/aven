import AvenCore
import Foundation

private struct TransferKey: Hashable {
    let profile: UUID
    let transfer: UInt64
}

private enum DownloadFlag {
    static let paused: UInt32 = 1 << 0
    static let canResume: UInt32 = 1 << 1
    static let blocked: UInt32 = 1 << 2
    static let canPause: UInt32 = 1 << 3
    static let canCancel: UInt32 = 1 << 4
    static let canResumeNow: UInt32 = 1 << 5
    static let canHide: UInt32 = 1 << 6
    static let updateMask = paused | canResume | blocked

    static func project(_ record: DownloadRecord) -> UInt32 {
        var flags = (record.paused ? paused : 0) | (record.canResume ? canResume : 0) | (record.blocked ? blocked : 0)
        if record.canHide { flags |= canHide }
        if record.state == .running && !record.blocked {
            let actions = DownloadPresentation(
                state: record.state, blocked: record.blocked, paused: record.paused, canResume: record.canResume
            ).contextActions(isScreenshot: false)
            if actions.contains(.pause) { flags |= canPause }
            if actions.contains(.cancel) { flags |= canCancel }
            if actions.contains(.resume) { flags |= canResumeNow }
        }
        return flags
    }
}

private final class DesktopDownloads {
    private var records: [TransferKey: DownloadRecord] = [:]
    private var visiting = false

    func update(
        key: TransferKey, name: String, path: String, source: String, mime: String,
        state: DownloadState, received: Int64, total: Int64, speed: Int64, flags: UInt32
    ) -> Bool {
        guard !visiting else { return false }
        var record: DownloadRecord
        if let existing = records[key] {
            guard existing.state == .running, name.isEmpty || name == existing.name,
                path.isEmpty || path == existing.path, source.isEmpty || source == existing.source,
                mime.isEmpty || mime == existing.mime
            else { return false }
            record = existing
        } else {
            guard path.isEmpty || Self.isAbsolutePath(path),
                source.isEmpty || URL(string: source).map(isDesktopPage) == true
            else { return false }
            record = DownloadRecord(
                id: "\(key.profile.uuidString):\(key.transfer)", profile: key.profile,
                name: name.isEmpty ? "Download" : name, path: path, source: source, mime: mime,
                state: state, started: Date())
        }
        guard !record.path.isEmpty || (state != .running && state != .complete) else { return false }
        record.state = state
        record.received = max(0, received)
        record.total = max(0, total)
        record.speed = state == .running ? max(0, speed) : 0
        record.paused = state == .running && flags & DownloadFlag.paused != 0
        record.canResume = state == .running && flags & DownloadFlag.canResume != 0
        record.blocked = record.blocked || flags & DownloadFlag.blocked != 0
        records[key] = record
        return true
    }

    func visit(profile: UUID?, visitor: DesktopDownloadVisitor, context: UnsafeMutableRawPointer?) {
        guard !visiting else { return }
        let visible = records.filter { profile == nil || $0.key.profile == profile }.sorted { lhs, rhs in
            lhs.value.started == rhs.value.started ? lhs.value.id > rhs.value.id : lhs.value.started > rhs.value.started
        }
        visiting = true
        defer { visiting = false }
        for (key, record) in visible {
            key.profile.uuidString.withCString { profile in
                record.name.withCString { name in
                    let title = record.blocked ? "Blocked" : record.paused ? "Paused" : record.state.title
                    title.withCString { status in
                        visitor(
                            context, key.transfer, profile, name, Int32(record.state.rawValue), status,
                            record.received, record.total, record.speed, DownloadFlag.project(record),
                            record.progress ?? -1)
                    }
                }
            }
        }
    }

    func overallProgress(profile: UUID?) -> Double {
        DownloadRecord.overallProgress(
            records.values.filter {
                $0.state == .running && !$0.blocked && (profile == nil || $0.profile == profile)
            }) ?? -1
    }

    private static func isAbsolutePath(_ path: String) -> Bool {
        #if os(Windows)
            return DesktopDownloadPath.isAbsolute(path, windows: true)
        #else
            return DesktopDownloadPath.isAbsolute(path, windows: false)
        #endif
    }
}

enum DesktopDownloadPath {
    static func isAbsolute(_ path: String, windows: Bool) -> Bool {
        let components: [Substring]
        if windows {
            if path.hasPrefix("\\\\") {
                guard !path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
                    return false
                }
                let components = path.dropFirst(2).split(separator: "\\", omittingEmptySubsequences: false)
                let invalid = CharacterSet(charactersIn: "<>:\"/|?*")
                guard components.count >= 3,
                    components.allSatisfy({
                        !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasSuffix(".") && !$0.hasSuffix(" ")
                            && !$0.unicodeScalars.contains(where: { invalid.contains($0) })
                    })
                else { return false }
                return components.dropFirst(2).allSatisfy {
                    let stem = $0.prefix { $0 != "." }.uppercased()
                    let numberedDevice =
                        stem.count == 4 && (stem.hasPrefix("COM") || stem.hasPrefix("LPT"))
                        && stem.last.map { "123456789\u{00B9}\u{00B2}\u{00B3}".contains($0) } == true
                    return !["CON", "PRN", "AUX", "NUL"].contains(stem) && !numberedDevice
                }
            }
            let prefix = Array(path.utf16.prefix(3))
            guard prefix.count == 3, (65...90).contains(prefix[0]) || (97...122).contains(prefix[0]),
                prefix[1] == 58, prefix[2] == 47 || prefix[2] == 92
            else { return false }
            components = path.dropFirst(3).split { $0 == "/" || $0 == "\\" }
        } else {
            guard path.hasPrefix("/") else { return false }
            components = path.split(separator: "/")
        }
        return !components.isEmpty && !components.contains { $0 == "." || $0 == ".." }
    }
}

public typealias DesktopDownloadVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UInt64, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, UnsafePointer<CChar>,
        Int64, Int64, Int64, UInt32, Double
    ) -> Void

@c(aven_core_downloads_open)
public func openDesktopDownloads() -> UnsafeMutableRawPointer {
    Unmanaged.passRetained(DesktopDownloads()).toOpaque()
}

@c(aven_core_downloads_close)
public func closeDesktopDownloads(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopDownloads>.fromOpaque(handle).release() }
}

@c(aven_core_downloads_update)
public func updateDesktopDownloads(
    _ handle: UnsafeMutableRawPointer?, _ transfer: UInt64, _ profile: UnsafePointer<CChar>?,
    _ name: UnsafePointer<CChar>?, _ path: UnsafePointer<CChar>?, _ source: UnsafePointer<CChar>?,
    _ mime: UnsafePointer<CChar>?, _ state: Int32, _ received: Int64, _ total: Int64, _ speed: Int64, _ flags: UInt32
) -> Int32 {
    func text(_ pointer: UnsafePointer<CChar>?) -> String? {
        guard let pointer else { return "" }
        return String(validatingCString: pointer)
    }
    guard let handle, let id = text(profile).flatMap(UUID.init(uuidString:)),
        let name = text(name), let path = text(path), let source = text(source), let mime = text(mime),
        let state = DownloadState(rawValue: Int(state)), flags & ~DownloadFlag.updateMask == 0
    else { return 0 }
    let downloads = Unmanaged<DesktopDownloads>.fromOpaque(handle).takeUnretainedValue()
    return downloads.update(
        key: TransferKey(profile: id, transfer: transfer), name: name, path: path, source: source, mime: mime,
        state: state, received: received, total: total, speed: speed, flags: flags) ? 1 : 0
}

private func downloadProfile(_ value: UnsafePointer<CChar>?) -> (valid: Bool, id: UUID?) {
    guard let value, value.pointee != 0 else { return (true, nil) }
    let profile = String(validatingCString: value).flatMap(UUID.init(uuidString:))
    return (profile != nil, profile)
}

@c(aven_core_downloads_visit)
public func visitDesktopDownloads(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopDownloadVisitor?
) {
    let filter = downloadProfile(profile)
    guard let handle, let visitor, filter.valid else { return }
    Unmanaged<DesktopDownloads>.fromOpaque(handle).takeUnretainedValue()
        .visit(profile: filter.id, visitor: visitor, context: context)
}

@c(aven_core_downloads_overall_progress)
public func desktopDownloadsOverallProgress(_ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?)
    -> Double
{
    let filter = downloadProfile(profile)
    guard let handle, filter.valid else { return -1 }
    return Unmanaged<DesktopDownloads>.fromOpaque(handle).takeUnretainedValue().overallProgress(profile: filter.id)
}

@c(aven_core_downloads_activity)
public func desktopDownloadsActivity(
    _ count: Int, _ received: UnsafePointer<Int64>?, _ totals: UnsafePointer<Int64>?, _ paused: UnsafePointer<UInt8>?,
    _ allPaused: UnsafeMutablePointer<Int32>?
) -> Double {
    allPaused?.pointee = 0
    guard count > 0, let received, let totals, let paused, let allPaused else { return -1 }
    var activity = DownloadActivity()
    for index in 0..<count {
        activity.include(received: received[index], total: totals[index], paused: paused[index] != 0)
    }
    allPaused.pointee = activity.allPaused ? 1 : 0
    return activity.progress ?? -1
}

@c(aven_core_download_age)
public func desktopDownloadAge(_ started: Double, _ now: Double) -> UnsafeMutablePointer<CChar>? {
    boundedDownloadAge(started, now).map(copyString)
}

let downloadTimestampRange: ClosedRange<Double> = 0...253_402_300_799

func boundedDownloadAge(_ started: Double, _ now: Double) -> String? {
    guard downloadTimestampRange.contains(started), downloadTimestampRange.contains(now) else { return nil }
    return DownloadPresentation.age(
        started: Date(timeIntervalSince1970: started), now: Date(timeIntervalSince1970: now))
}
