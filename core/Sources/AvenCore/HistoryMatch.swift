import Foundation

public struct HistoryMatch: Equatable, Identifiable, Sendable {
    public let url: URL
    public let title: String
    public let visitedAt: Date
    public let visitCount: Int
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
        visitCount = max(1, snapshot["visits"] as? Int ?? 1)
    }

    /// Keep frequency dominant while letting old destinations gradually lose priority.
    public static func ranked(_ rows: [Self], now: Date = Date()) -> [Self] {
        let month: TimeInterval = 30 * 24 * 60 * 60
        let scored: [(row: Self, score: Double)] = rows.map { row in
            let age = max(0, now.timeIntervalSince(row.visitedAt))
            return (row: row, score: Double(row.visitCount) / (1 + age / month))
        }
        return scored.sorted {
            $0.score == $1.score ? $0.row.visitedAt > $1.row.visitedAt : $0.score > $1.score
        }.map(\.row)
    }
}
