import AppKit
import AvenBridge
import AvenCore

@MainActor
final class SmartPageReader {
    private weak var store: AvenStore?
    private var pages: [UUID: (page: AVPage, valid: () -> Bool)] = [:]
    init(store: AvenStore) { self.store = store }

    func reconcile() {
        for (id, entry) in pages where !entry.valid() {
            entry.page.accessLocked = true
            store?.engine?.closePage(entry.page.identifier)
            pages[id] = nil
        }
    }
    func stop() {
        for entry in pages.values {
            entry.page.accessLocked = true
            store?.engine?.closePage(entry.page.identifier)
        }
        pages.removeAll()
    }

    func read(
        url: URL, profile: UUID, accepts: @escaping (URL) -> Bool,
        ready: @escaping (EssentialPageSnapshot) -> Bool = { !$0.items.isEmpty }, valid: @escaping () -> Bool
    ) async throws
        -> EssentialPageSnapshot
    {
        var active = true
        let isCurrent = { [weak self] in active && self?.store?.isProfileAccessible(profile) == true && valid() }
        guard let engine = store?.engine, EssentialService.safe(url), isCurrent() else {
            throw DynamicEssentials.Failure.unavailable
        }
        let ticket = UUID(), identifier = UUID().uuidString
        var created: AVPage?, finished = false
        defer {
            active = false
            pages[ticket] = nil
            if let created { engine.closePage(created.identifier) }
        }
        engine.createPage(identifier, profile: profile.uuidString) { [weak engine] page, _ in
            guard isCurrent() else {
                if let page { engine?.closePage(page.identifier) }
                finished = true
                return
            }
            created = page; finished = true
        }
        for _ in 0..<100 where !finished { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        guard let page = created, isCurrent() else { throw DynamicEssentials.Failure.unavailable }
        pages[ticket] = (page, isCurrent)
        page.resize(to: NSSize(width: 1100, height: 900))
        page.loadLinkPreview(url)
        page.setVisible(false)
        var last: EssentialPageSnapshot?
        for attempt in 0..<20 {
            try await Task.sleep(for: .seconds(1))
            try Task.checkCancellation()
            guard isCurrent(), !page.accessLocked else { throw CancellationError() }
            guard !page.loading else { continue }
            if let address = page.committedURL, !accepts(address) { throw DynamicEssentials.Failure.accountChanged }
            if let result = try? await snapshot(page) {
                guard accepts(result.url) else { throw DynamicEssentials.Failure.accountChanged }
                if result.signedOut { throw DynamicEssentials.Failure.signedOut }
                last = result
                if ready(result) || attempt >= 7 { return result }
            }
        }
        if let last { return last }
        throw DynamicEssentials.Failure.unavailable
    }

    func snapshot(_ page: AVPage) async throws -> EssentialPageSnapshot {
        guard !page.accessLocked, page.responds(to: #selector(AVPage.extractEssentialPreview(_:))) else {
            throw DynamicEssentials.Failure.unavailable
        }
        var response: String?, finished = false
        page.extractEssentialPreview? {
            response = $0; finished = true
        }
        for _ in 0..<50 where !finished { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        guard !page.accessLocked, let response, response.utf8.count <= 131072, let data = response.data(using: .utf8)
        else { throw DynamicEssentials.Failure.unavailable }
        return try JSONDecoder().decode(EssentialPageSnapshot.self, from: data)
    }
}
