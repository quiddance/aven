import AvenCore
import CryptoKit
import Foundation
import WebKit

@MainActor
package final class WebKitContentBlocker {
    nonisolated private static let identifierPrefix = "Aven.NetworkFilters."
    private let sources: URL
    private let store: WKContentRuleListStore
    private var active: [WebKitBlockingRules.Category: [WKContentRuleList]] = [:]
    private var version = UUID()
    private var translations: [WebKitBlockingRules.Category: WebKitBlockingRules.Translation] = [:]

    package init?(sources: URL? = Bundle.main.url(forResource: "lists", withExtension: nil)) {
        guard let sources, let store = WKContentRuleListStore.default() else { return nil }
        self.sources = sources
        self.store = store
    }

    package func rules(for settings: ContentBlockingPreferences) async throws -> [WKContentRuleList] {
        let request = UUID()
        version = request
        var candidate = active
        for category in WebKitBlockingRules.Category.allCases where category.enabled(in: settings) {
            try Task.checkCancellation()
            let source = sources.appendingPathComponent(category.rawValue + ".txt")
            let fingerprint = try Self.sourceFingerprint(source)
            let variant = Self.listPrefix(
                category: category, source: fingerprint, allowed: category.allowedHosts(in: settings))
            if candidate[category]?.first?.identifier.hasPrefix(variant) == true { continue }
            let identifiers = (await store.availableIdentifiers() ?? []).filter { $0.hasPrefix(variant) }.sorted()
            if let count = identifiers.first.flatMap({ Self.expectedCount(in: $0, prefix: variant) }),
                count == identifiers.count
            {
                var saved: [WKContentRuleList] = []
                for identifier in identifiers {
                    try Task.checkCancellation()
                    if let list = try? await store.contentRuleList(forIdentifier: identifier) { saved.append(list) }
                }
                if saved.count == count {
                    candidate[category] = saved
                    continue
                }
            }

            let prepared = try await Self.prepare(
                source: source, cached: translations[category], hosts: category.allowedHosts(in: settings))
            translations[category] = prepared.translation
            var lists: [WKContentRuleList] = []
            for (index, rules) in prepared.chunks.enumerated() {
                try Task.checkCancellation()
                let identifier = variant + "\(prepared.chunks.count).\(index)"
                if let saved = try? await store.contentRuleList(forIdentifier: identifier) {
                    lists.append(saved)
                    continue
                }
                guard
                    let compiled = try await store.compileContentRuleList(
                        forIdentifier: identifier, encodedContentRuleList: rules)
                else { throw CocoaError(.fileReadCorruptFile) }
                lists.append(compiled)
            }
            candidate[category] = lists
        }
        try Task.checkCancellation()
        guard version == request else { throw CancellationError() }
        active = candidate
        let kept = Set(candidate.values.flatMap { $0.map(\.identifier) })
        let deviceDefaults = WebKitBlockingRules.Category.allCases.map { category in
            (try? Self.sourceFingerprint(sources.appendingPathComponent(category.rawValue + ".txt")))
                .map { Self.listPrefix(category: category, source: $0, allowed: []) }
        }.compactMap { $0 }
        for identifier in await store.availableIdentifiers() ?? []
        where identifier.hasPrefix(Self.identifierPrefix) && !kept.contains(identifier)
            && !deviceDefaults.contains(where: identifier.hasPrefix)
        {
            try Task.checkCancellation()
            guard version == request else { throw CancellationError() }
            try? await store.removeContentRuleList(forIdentifier: identifier)
        }
        return WebKitBlockingRules.Category.allCases.flatMap { category in
            category.enabled(in: settings) ? candidate[category] ?? [] : []
        }
    }

    private static func expectedCount(in identifier: String, prefix: String) -> Int? {
        Int(identifier.dropFirst(prefix.count).split(separator: ".").first ?? "")
    }

    private nonisolated static func listPrefix(
        category: WebKitBlockingRules.Category, source: String, allowed: [String]
    ) -> String {
        identifierPrefix + "v3." + category.rawValue + "." + source + "."
            + digest(Data(allowed.joined(separator: "\n").utf8)) + "."
    }

    private nonisolated static func sourceFingerprint(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return digest(data)
    }

    private nonisolated static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func prepare(
        source: URL, cached: WebKitBlockingRules.Translation?, hosts: [String]
    ) async throws -> (translation: WebKitBlockingRules.Translation, chunks: [String]) {
        // Decode the pinned inputs only when the compiled cache misses.
        let worker = Task.detached(priority: .userInitiated) {
            let translated: WebKitBlockingRules.Translation
            if let cached {
                translated = cached
            } else {
                let content = try String(contentsOf: source, encoding: .utf8)
                translated = WebKitBlockingRules.translate(content)
            }
            guard !translated.blocks.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let chunks = try translated.chunks(allowing: hosts).map { rules in
                try Task.checkCancellation()
                return String(decoding: try encoder.encode(rules), as: UTF8.self)
            }
            return (translated, chunks)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
