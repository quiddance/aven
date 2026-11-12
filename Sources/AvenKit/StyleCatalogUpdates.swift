import Combine
import Foundation

public struct SiteStyleCatalog: Equatable, Sendable {
    public let styles: [String: String]
    public let cleanup: [String: [SiteCleanupFeature]]
    public var hosts: Set<String> { Set(styles.keys).union(cleanup.keys) }

    public func cleanupFeatures(for host: String) -> [SiteCleanupFeature] {
        var candidate = host
        while !candidate.isEmpty {
            if let features = cleanup[candidate] { return features }
            if styles[candidate] != nil { return [] }
            guard let dot = candidate.firstIndex(of: ".") else { break }
            candidate = String(candidate[candidate.index(after: dot)...])
        }
        return []
    }

    public func resolvedCSS(for rule: SiteTransparencyRule, transparent: Bool) -> String {
        var parts: [String] = []
        if transparent && rule.enabled {
            parts.append(TransparencyCatalog.css(for: rule.host, in: styles) ?? TransparencyCatalog.baseCSS)
        }
        parts += cleanupFeatures(for: rule.host).filter { rule.cleanupEnabled($0, defaultEnabled: transparent) }.map(
            \.css)
        if transparent && rule.enabled && !rule.css.isEmpty { parts.append(rule.css) }
        return parts.joined(separator: "\n")
    }

    public var defaultStyles: [String: String] {
        Dictionary(
            uniqueKeysWithValues: hosts.map {
                ($0, resolvedCSS(for: SiteTransparencyRule(host: $0), transparent: true))
            })
    }

    static func parse(_ data: Data) throws -> SiteStyleCatalog {
        struct Source: Decodable {
            let website: [String: [String: String]]
            let mapping: [String: [String]]?
        }
        guard data.count <= 8_000_000 else { throw CatalogError.invalid }
        let source = try JSONDecoder().decode(Source.self, from: data)
        let order = try orderedFeatures(data)
        guard !source.website.isEmpty, source.website.count <= 5_000,
            order.count == source.website.count
        else { throw CatalogError.invalid }
        var styles: [String: String] = [:]
        var cleanup: [String: [SiteCleanupFeature]] = [:]
        for (key, names) in order {
            guard let host = sourceHost(key, filename: true), let features = source.website[key],
                !features.isEmpty, features.count <= 256, names.count == features.count,
                Set(names).count == features.count,
                features.allSatisfy({
                    !$0.key.isEmpty && $0.key.utf8.count <= 512 && $0.value.utf8.count <= 100_000
                        && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                })
            else { throw CatalogError.invalid }
            let transparent = names.filter { $0.lowercased().contains("transparency") }.compactMap { features[$0] }
            styles[host] = transparent.isEmpty ? nil : transparent.joined(separator: "\n")
            let optional = names.filter { !$0.lowercased().contains("transparency") }.compactMap { name in
                features[name].map { SiteCleanupFeature(id: name, css: $0) }
            }
            cleanup[host] = optional.isEmpty ? nil : optional
        }
        for (key, aliases) in source.mapping ?? [:] {
            guard let host = sourceHost(key, filename: true), aliases.count <= 1_000 else { throw CatalogError.invalid }
            for alias in aliases {
                guard let alias = sourceHost(alias, filename: false) else { throw CatalogError.invalid }
                guard styles[alias] == nil && cleanup[alias] == nil else { continue }
                styles[alias] = styles[host]
                cleanup[alias] = cleanup[host]
            }
        }
        guard !styles.isEmpty || !cleanup.isEmpty else { throw CatalogError.invalid }
        return SiteStyleCatalog(styles: styles, cleanup: cleanup)
    }

    private static func sourceHost(_ input: String, filename: Bool) -> String? {
        var host = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if filename {
            guard host.hasSuffix(".css") else { return nil }
            host = String(host.dropLast(4))
        }
        if host.hasPrefix("+") || host.hasPrefix("-") { host.removeFirst() }
        host = host.trimmingCharacters(in: .whitespaces)
        guard let normalized = SiteTransparencyRule.normalizedHost(host),
            host == normalized || host == "www." + normalized
        else { return nil }
        return normalized
    }

    // JSON dictionaries discard the order that determines the CSS cascade.
    private static func orderedFeatures(_ data: Data) throws -> [(String, [String])] {
        let bytes = [UInt8](data)
        var index = 0, depth = 0
        var topKey = "", inWebsites = false
        var result: [(String, [String])] = []
        while index < bytes.count {
            switch bytes[index] {
            case 123:
                if depth == 1 { inWebsites = topKey == "website" }
                depth += 1
            case 125:
                depth -= 1
                if depth == 1 { inWebsites = false }
            case 34:
                let start = index
                index += 1
                while index < bytes.count && bytes[index] != 34 {
                    if bytes[index] == 92 { index += 1 }
                    index += 1
                }
                guard index < bytes.count else { throw CatalogError.invalid }
                let end = index
                var next = index + 1
                while next < bytes.count && [9, 10, 13, 32].contains(bytes[next]) { next += 1 }
                if next < bytes.count && bytes[next] == 58 {
                    let key = try JSONDecoder().decode(String.self, from: Data(bytes[start...end]))
                    if depth == 1 { topKey = key }
                    if inWebsites && depth == 2 { result.append((key, [])) }
                    if inWebsites && depth == 3 && !result.isEmpty { result[result.count - 1].1.append(key) }
                }
            default: break
            }
            index += 1
        }
        return result
    }
}

private enum CatalogError: Error { case invalid, response }

@MainActor
public final class SiteStyleUpdates: ObservableObject {
    public static let sourceURL = URL(
        string: "https://raw.githubusercontent.com/sameerasw/my-internet/main/styles.json")!
    public static let checkInterval: TimeInterval = 24 * 60 * 60
    @Published public private(set) var catalog = TransparencyCatalog.bundled
    @Published public private(set) var updating = false
    @Published public private(set) var lastChecked: Date?
    @Published public private(set) var updateError: String?
    var onUpdate: (() -> Void)?
    typealias Fetch = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    private let cacheURL: URL?
    private let fetch: Fetch
    private var timer: Timer?
    private var requestTask: Task<(Data, HTTPURLResponse), Error>?
    private var lastAttempt: Date?
    private var saved: Cache?

    private struct Cache: Codable {
        let fetchedWithConsent: Bool
        let data: Data
        let checkedAt: Date
        let etag: String?
    }

    init(cacheURL: URL?, fetch: @escaping Fetch = { try await SiteStyleUpdates.download($0) }) {
        self.cacheURL = cacheURL
        self.fetch = fetch
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), data.count <= 12_000_000,
            let saved = try? JSONDecoder().decode(Cache.self, from: data), saved.fetchedWithConsent,
            let catalog = try? SiteStyleCatalog.parse(saved.data)
        {
            self.saved = saved
            self.catalog = catalog
            lastChecked = saved.checkedAt
        }
    }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.timer != nil else { return }
                await self.check()
            }
        }
        Task { [weak self] in
            guard let self, self.timer != nil else { return }
            await self.check()
        }
    }

    public func stop() {
        timer?.invalidate(); timer = nil
        requestTask?.cancel()
    }

    public func check(force: Bool = false) async { await check(force: force, now: Date()) }

    func check(force: Bool, now: Date) async {
        guard let cacheURL else { return }
        guard !updating else { return }
        if !force {
            if let lastChecked, (0..<Self.checkInterval).contains(now.timeIntervalSince(lastChecked)) { return }
            if let lastAttempt, (0..<3600).contains(now.timeIntervalSince(lastAttempt)) { return }
        }
        lastAttempt = now
        updating = true
        updateError = nil
        var request = URLRequest(url: Self.sourceURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if force {
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        } else if let etag = saved?.etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let fetch = fetch
        let task = Task { try await fetch(request) }
        requestTask = task
        defer { requestTask = nil; updating = false }
        do {
            let (data, response) = try await task.value
            guard !task.isCancelled else { return }
            guard response.url?.scheme == "https", response.url?.host == Self.sourceURL.host else {
                throw CatalogError.response
            }
            let next: SiteStyleCatalog
            let raw: Data
            if response.statusCode == 304, let saved {
                next = catalog; raw = saved.data
            } else {
                guard response.statusCode == 200 else { throw CatalogError.response }
                next = try await Task.detached(priority: .utility) { try SiteStyleCatalog.parse(data) }.value
                raw = data
            }
            guard !task.isCancelled else { return }
            let etag = response.value(forHTTPHeaderField: "ETag") ?? (response.statusCode == 304 ? saved?.etag : nil)
            let cache = Cache(fetchedWithConsent: true, data: raw, checkedAt: now, etag: etag)
            let encoded = try JSONEncoder().encode(cache)
            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoded.write(to: cacheURL, options: .atomic)
            saved = cache
            lastChecked = now
            if next != catalog { catalog = next; onUpdate?() }
        } catch is CancellationError {
            return
        } catch {
            updateError = "Couldn’t update styles. Your current styles are still available."
        }
    }

    nonisolated private static func download(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request, delegate: SiteStyleRedirectPolicy())
        guard let response = response as? HTTPURLResponse,
            response.url?.scheme == "https", response.url?.host == sourceURL.host,
            response.expectedContentLength <= 8_000_000
        else { throw CatalogError.response }
        guard response.statusCode == 200 else { return (Data(), response) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < 8_000_000 else { throw CatalogError.invalid }
            data.append(byte)
        }
        return (data, response)
    }
}

private final class SiteStyleRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let url = request.url
        let sameOrigin =
            url?.scheme == "https" && response.url?.scheme == "https"
            && url?.host == response.url?.host && url?.user == nil && url?.password == nil
            && (url?.port ?? 443) == (response.url?.port ?? 443)
        completionHandler(sameOrigin ? request : nil)
    }
}
