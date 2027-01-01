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

extension HistoryMatch {
    /// Profile history only accepts the address the store would retain.
    /// Other history sources may also supply local documents.
    package var isProfileHistoryDestination: Bool { Self.profileDestination(for: url)?.url == url }

    package static func profileDestination(for url: URL) -> (url: URL, hasSensitiveFields: Bool)? {
        guard url.absoluteString.utf8.count <= 16_384,
            url.user == nil, url.password == nil, WebsiteProfile.host(of: url) != nil,
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let sensitiveFields: Set<String> = [
            "access_token", "api_key", "apikey", "auth", "auth_token", "authorization", "client_secret", "code",
            "credential", "credentials", "id_token", "jwt", "otp", "pass", "passwd", "password", "refresh_token",
            "secret", "session_token", "signature", "sig", "token",
        ]
        var hasSensitiveFields = parts.fragment != nil
        if let items = parts.percentEncodedQueryItems {
            let publicItems = items.filter {
                let decoded = $0.name.removingPercentEncoding ?? $0.name
                let name = decoded.lowercased().replacingOccurrences(of: "-", with: "_")
                return !sensitiveFields.contains(name) && !name.hasSuffix("_token") && !name.hasSuffix("_signature")
            }
            if publicItems.count < items.count {
                hasSensitiveFields = true
                parts.percentEncodedQueryItems = publicItems.isEmpty ? nil : publicItems
            }
        }
        parts.fragment = nil
        return parts.url.map { ($0, hasSensitiveFields) }
    }
}
