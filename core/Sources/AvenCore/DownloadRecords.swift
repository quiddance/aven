import Foundation

public struct DownloadRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var profile: UUID
    public var name: String
    public var path: String
    public var source: String
    public var mime: String
    public var state: DownloadState
    public var started: Date
    public var received: Int64 = 0
    public var total: Int64 = 0
    public var speed: Int64 = 0
    public var paused = false
    public var canResume = false
    public var blocked = false
    package var fileIdentity: String?
    public var host: String { URL(string: source)?.host ?? "" }
    package var canHide: Bool { state != .running }
    public var isScreenshot: Bool { id.hasPrefix("capture:") }
    public var progress: Double? { total > 0 ? min(1, Double(received) / Double(total)) : nil }

    package func previewPath(acceptsPath: (String) -> Bool) -> String? {
        guard state == .complete, !blocked, fileIdentity != nil, acceptsPath(path) else { return nil }
        return path
    }

    package static func overallProgress(_ active: [Self]) -> Double? {
        guard !active.isEmpty, active.allSatisfy({ $0.total > 0 }) else { return nil }
        return min(1, active.reduce(0) { $0 + Double($1.received) } / active.reduce(0) { $0 + Double($1.total) })
    }
    public init(
        id: String, profile: UUID, name: String, path: String, source: String, mime: String, state: DownloadState,
        started: Date
    ) {
        self.id = id; self.profile = profile; self.name = name; self.path = path; self.source = source
        self.mime = mime; self.state = state; self.started = started
    }
    package init?(snapshot: [String: Any], acceptsPath: (String) -> Bool) {
        guard let id = snapshot["id"] as? String, let profileText = snapshot["profile"] as? String,
            let profile = UUID(uuidString: profileText),
            id.hasPrefix(profileText + ":"), UUID(uuidString: String(id.dropFirst(profileText.count + 1))) != nil,
            let name = snapshot["name"] as? String, let path = snapshot["path"] as? String,
            path.isEmpty || acceptsPath(path), let source = snapshot["source"] as? String,
            let mime = snapshot["mime"] as? String,
            let state = (snapshot["state"] as? NSNumber).flatMap({ DownloadState(rawValue: $0.intValue) }),
            let time = snapshot["started"] as? NSNumber, time.doubleValue.isFinite
        else { return nil }
        self.init(
            id: id, profile: profile, name: name.isEmpty ? "Download" : name, path: path, source: source, mime: mime,
            state: state, started: Date(timeIntervalSince1970: time.doubleValue))
        received = max(0, (snapshot["received"] as? NSNumber)?.int64Value ?? 0)
        total = max(0, (snapshot["total"] as? NSNumber)?.int64Value ?? 0)
        speed = max(0, (snapshot["speed"] as? NSNumber)?.int64Value ?? 0)
        paused = (snapshot["paused"] as? NSNumber)?.boolValue ?? false
        canResume = (snapshot["canResume"] as? NSNumber)?.boolValue ?? false
        blocked = (snapshot["blocked"] as? NSNumber)?.boolValue ?? false
    }
}

package struct DownloadFileReference {
    package let path: String
    package var bookmark: Data?
    package var identity: String?

    package init(path: String, bookmark: Data? = nil, identity: String? = nil) {
        self.path = path
        self.bookmark = bookmark
        self.identity = identity
    }

    package static func forEnginePath(
        _ path: String, previousEnginePath: String?, resolved: Self?
    ) -> Self {
        if path == previousEnginePath, let resolved { return resolved }
        return Self(path: path)
    }

    package func available(for record: DownloadRecord, currentIdentity: String?) -> Bool {
        record.state != .complete || record.blocked || (currentIdentity != nil && currentIdentity == identity)
    }

    package func canReconcile(currentIdentity: String?) -> Bool {
        currentIdentity != nil && (identity == nil || currentIdentity == identity)
    }
}

extension DownloadFilter {
    package var searchExpression: String? {
        let terms = query.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return terms.isEmpty ? nil : terms.map { "\"\($0)\"*" }.joined(separator: " AND ")
    }
}

package struct DownloadQueries {
    package private(set) var revision = UUID()
    private var paging = false

    package init() {}

    package mutating func reset() -> UUID {
        revision = UUID()
        paging = false
        return revision
    }

    package mutating func beginPage(hasMore: Bool) -> UUID? {
        guard hasMore, !paging else { return nil }
        paging = true
        return revision
    }

    package func isCurrent(_ request: UUID) -> Bool { revision == request }

    package mutating func finishPage(_ request: UUID) {
        if isCurrent(request) { paging = false }
    }
}
