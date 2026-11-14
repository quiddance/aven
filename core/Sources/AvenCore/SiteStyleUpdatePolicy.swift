import Foundation

package enum CatalogError: Error { case invalid, response }

package struct SiteStyleUpdatePolicy {
    package static let sourceURL = URL(
        string: "https://raw.githubusercontent.com/sameerasw/my-internet/main/styles.json")!
    package static let checkInterval: TimeInterval = 24 * 60 * 60
    package static let retryInterval: TimeInterval = 60 * 60
    package static let maximumCatalogSize = 8_000_000
    package static let maximumCacheSize = 12_000_000

    package struct Cache: Codable {
        let fetchedWithConsent: Bool
        let data: Data
        package let checkedAt: Date
        let etag: String?
    }

    package struct Request: Equatable {
        private let id = UUID()
        let checkedAt: Date
        package let force: Bool
        package let etag: String?
    }

    package enum Payload {
        case unchanged(Data), replace(Data)
    }

    private var saved: Cache?
    private var lastAttempt: Date?
    private var active: Request?

    package init(saved: Cache? = nil) {
        self.saved = saved
    }

    package static func loadCache(_ bytes: Data) -> (cache: Cache, catalog: SiteStyleCatalog)? {
        guard bytes.count <= maximumCacheSize,
            let cache = try? JSONDecoder().decode(Cache.self, from: bytes), cache.fetchedWithConsent,
            let catalog = try? SiteStyleCatalog.parse(cache.data)
        else { return nil }
        return (cache, catalog)
    }

    package mutating func begin(force: Bool, now: Date) -> Request? {
        guard active == nil else { return nil }
        if !force {
            if let saved, (0..<Self.checkInterval).contains(now.timeIntervalSince(saved.checkedAt)) { return nil }
            if let lastAttempt, (0..<Self.retryInterval).contains(now.timeIntervalSince(lastAttempt)) { return nil }
        }
        let request = Request(checkedAt: now, force: force, etag: force ? nil : saved?.etag)
        lastAttempt = now
        active = request
        return request
    }

    package mutating func finish(_ request: Request) {
        if active == request { active = nil }
    }

    package func payload(url: URL?, status: Int, data: Data) throws -> Payload {
        guard Self.accepts(url) else { throw CatalogError.response }
        if status == 304, let saved { return .unchanged(saved.data) }
        guard status == 200 else { throw CatalogError.response }
        return .replace(data)
    }

    package func cache(_ request: Request, data: Data, status: Int, etag: String?) -> Cache {
        Cache(
            fetchedWithConsent: true, data: data, checkedAt: request.checkedAt,
            etag: etag ?? (status == 304 ? saved?.etag : nil))
    }

    package mutating func didWrite(_ cache: Cache) { saved = cache }

    package static func accepts(_ url: URL?) -> Bool {
        url?.scheme == "https" && url?.host == sourceURL.host
    }

    package static func permitsRedirect(from previous: URL?, to next: URL?) -> Bool {
        next?.scheme == "https" && previous?.scheme == "https"
            && next?.host == previous?.host && next?.user == nil && next?.password == nil
            && (next?.port ?? 443) == (previous?.port ?? 443)
    }
}
