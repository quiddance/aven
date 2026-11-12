import Foundation

public struct HistoryMatch: Equatable, Identifiable, Sendable {
    public let url: URL
    public let title: String
    public let visitedAt: Date
    public var id: URL { url }
    public var displayTitle: String { title.isEmpty ? url.host ?? url.lastPathComponent : title }

    public init?(snapshot: [String: Any]) {
        guard let address = snapshot["url"] as? String, address.utf8.count <= 16_384,
            let url = URL(string: address), ["http", "https", "file"].contains(url.scheme?.lowercased() ?? ""),
            url.user == nil, url.password == nil,
            url.isFileURL || url.host?.isEmpty == false,
            let visited = snapshot["visited"] as? Double, visited.isFinite, visited >= 0
        else { return nil }
        self.url = url
        title = String((snapshot["title"] as? String ?? "").prefix(2048))
        visitedAt = Date(timeIntervalSince1970: visited)
    }
}

extension AvenStore {
    public func commandBarClosedTabs(matching query: String) -> [AvenTab] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<URL>()
        return (workspace.archivedTabs ?? []).reversed().filter {
            $0.profileID == commandProfileID
                && (text.isEmpty
                    || $0.tab.displayTitle.localizedCaseInsensitiveContains(text)
                    || $0.tab.title.localizedCaseInsensitiveContains(text)
                    || $0.tab.url.absoluteString.localizedCaseInsensitiveContains(text))
                && seen.insert($0.tab.url).inserted
        }.map(\.tab)
    }

    public func commandBarHistory(matching query: String) async throws -> [HistoryMatch] {
        guard !isPrivate, let engine else { return [] }
        let profile = commandProfileID.uuidString
        let (rows, failure) = await withCheckedContinuation { continuation in
            engine.history(matching: query.trimmingCharacters(in: .whitespacesAndNewlines), profile: profile) {
                rows, failure in continuation.resume(returning: (rows, failure))
            }
        }
        if let failure {
            throw NSError(domain: "AvenHistory", code: 1, userInfo: [NSLocalizedDescriptionKey: failure])
        }
        return (rows ?? []).compactMap(HistoryMatch.init(snapshot:))
    }
}
