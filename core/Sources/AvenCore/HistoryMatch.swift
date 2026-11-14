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
