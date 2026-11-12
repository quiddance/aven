import AvenCore
import Combine
import Foundation

public typealias SiteStyleCatalog = AvenCore.SiteStyleCatalog

@MainActor
public final class SiteStyleUpdates: ObservableObject {
    public static let sourceURL = SiteStyleUpdatePolicy.sourceURL
    public static let checkInterval = SiteStyleUpdatePolicy.checkInterval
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
    private var policy: SiteStyleUpdatePolicy

    init(cacheURL: URL?, fetch: @escaping Fetch = { try await SiteStyleUpdates.download($0) }) {
        self.cacheURL = cacheURL
        self.fetch = fetch
        if let cacheURL, let data = try? Data(contentsOf: cacheURL),
            let (saved, catalog) = SiteStyleUpdatePolicy.loadCache(data)
        {
            policy = SiteStyleUpdatePolicy(saved: saved)
            self.catalog = catalog
            lastChecked = saved.checkedAt
        } else {
            policy = SiteStyleUpdatePolicy()
        }
    }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: SiteStyleUpdatePolicy.retryInterval, repeats: true) {
            [weak self] _ in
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
        guard let cacheURL, let update = policy.begin(force: force, now: now) else { return }
        updating = true
        updateError = nil
        var request = URLRequest(url: Self.sourceURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if update.force {
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        } else if let etag = update.etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let fetch = fetch
        let task = Task { try await fetch(request) }
        requestTask = task
        defer {
            policy.finish(update)
            requestTask = nil
            updating = false
        }
        do {
            let (data, response) = try await task.value
            guard !task.isCancelled else { return }
            let next: SiteStyleCatalog
            let raw: Data
            switch try policy.payload(url: response.url, status: response.statusCode, data: data) {
            case .unchanged(let cached):
                next = catalog
                raw = cached
            case .replace(let received):
                next = try await Task.detached(priority: .utility) { try SiteStyleCatalog.parse(received) }.value
                raw = received
            }
            guard !task.isCancelled else { return }
            let cache = policy.cache(
                update, data: raw, status: response.statusCode, etag: response.value(forHTTPHeaderField: "ETag"))
            let encoded = try JSONEncoder().encode(cache)
            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoded.write(to: cacheURL, options: .atomic)
            policy.didWrite(cache)
            lastChecked = cache.checkedAt
            if next != catalog { catalog = next; onUpdate?() }
        } catch is CancellationError {
            return
        } catch {
            if !task.isCancelled { updateError = "Couldn’t update styles. Your current styles are still available." }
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
            SiteStyleUpdatePolicy.accepts(response.url),
            response.expectedContentLength <= SiteStyleUpdatePolicy.maximumCatalogSize
        else { throw CatalogError.response }
        guard response.statusCode == 200 else { return (Data(), response) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < SiteStyleUpdatePolicy.maximumCatalogSize else { throw CatalogError.invalid }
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
        completionHandler(SiteStyleUpdatePolicy.permitsRedirect(from: response.url, to: request.url) ? request : nil)
    }
}
