import Foundation

package struct LiveFolderRefreshPolicy: Sendable {
    package struct Connection: Hashable, Sendable {
        package let profile: UUID
        package let id: UUID
        package init(profile: UUID, id: UUID) { self.profile = profile; self.id = id }
    }
    package struct Request: Equatable, Sendable {
        package let id: UUID
        package let folder: UUID
        package let connection: Connection
        package let revision: UUID
    }

    private var active: [UUID: Request] = [:]
    private var retryAfter: [Connection: Date] = [:]
    package init() {}

    package mutating func begin(
        folder: UUID, profile: UUID, source: LiveFolderSource, preferences: LiveFolderPreferences,
        checked: Date?, force: Bool, now: Date
    ) -> Request? {
        let connection = Connection(profile: profile, id: source.connectionID)
        guard source.profileID == profile, active[folder] == nil,
            !active.values.contains(where: { $0.connection == connection }),
            force || (!source.paused && preferences.automaticRefresh),
            retryAfter[connection].map({ $0 <= now }) ?? true,
            force || checked.map({ now.timeIntervalSince($0) >= Double(preferences.refreshMinutes) * 60 }) ?? true
        else { return nil }
        let request = Request(id: UUID(), folder: folder, connection: connection, revision: source.revision)
        active[folder] = request
        return request
    }

    package func isCurrent(_ request: Request) -> Bool { active[request.folder] == request }
    package func accepts(_ request: Request, profile: UUID, source: LiveFolderSource) -> Bool {
        isCurrent(request) && request.connection.profile == profile && source.profileID == profile
            && request.connection.id == source.connectionID && request.revision == source.revision
    }
    @discardableResult
    package mutating func finish(_ request: Request) -> Bool {
        guard isCurrent(request) else { return false }
        active[request.folder] = nil
        return true
    }
    package mutating func rateLimited(_ request: Request, now: Date) {
        guard isCurrent(request) else { return }
        retryAfter[request.connection] = now.addingTimeInterval(900)
    }
    package mutating func cancel(_ folder: UUID) { active[folder] = nil }
    package mutating func cancelAll() { active.removeAll() }
    package mutating func cancelConnection(profile: UUID, connection: UUID) {
        let key = Connection(profile: profile, id: connection)
        active = active.filter { $0.value.connection != key }
        retryAfter[key] = nil
    }
    package mutating func retainConnections(_ connections: Set<Connection>) {
        retryAfter = retryAfter.filter { connections.contains($0.key) }
    }
}
