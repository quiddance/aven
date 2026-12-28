import Foundation

public struct SiteStyleCatalog: Equatable, Sendable {
    public let styles: [String: String]
    public let cleanup: [String: [SiteCleanupFeature]]
    public var hosts: Set<String> { Set(styles.keys).union(cleanup.keys) }

    package static let baseCSS = "html, body { background: transparent !important; }"

    package init(styles: [String: String], cleanup: [String: [SiteCleanupFeature]]) {
        self.styles = styles
        self.cleanup = cleanup
    }

    package static func css(for host: String, in styles: [String: String]) -> String? {
        var candidate = host
        while !candidate.isEmpty {
            if let css = styles[candidate] { return css }
            guard let dot = candidate.firstIndex(of: ".") else { break }
            candidate = String(candidate[candidate.index(after: dot)...])
        }
        return nil
    }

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

    /// Adding CSS or hiding a node must not turn a previously opaque page transparent.
    package func appearanceDraft(for host: String, inheriting rule: SiteTransparencyRule?) -> SiteTransparencyRule {
        if var rule {
            rule.host = host
            return rule
        }
        let supported = Self.css(for: host, in: styles) != nil || !cleanupFeatures(for: host).isEmpty
        return SiteTransparencyRule(host: host, enabled: supported)
    }

    public func resolvedCSS(for rule: SiteTransparencyRule, transparent: Bool) -> String {
        var parts: [String] = []
        if transparent && rule.enabled {
            parts.append(Self.css(for: rule.host, in: styles) ?? Self.baseCSS)
        }
        parts += cleanupFeatures(for: rule.host).filter { rule.cleanupEnabled($0, defaultEnabled: transparent) }.map(
            \.css)
        if let elements = rule.hiddenElements {
            parts += elements.map { "\($0.selector) { display: none !important; }" }
        }
        if rule.appliesCustomCSS(transparent: transparent) { parts.append(rule.css) }
        let sheet = parts.joined(separator: "\n")
        if let tint = rule.tint?.directive { return tint + sheet }
        // Keep a comment in authored CSS from becoming a browser directive.
        return sheet.hasPrefix("/*aven-tint:") ? "\n" + sheet : sheet
    }

    public var defaultStyles: [String: String] {
        Dictionary(
            uniqueKeysWithValues: hosts.map {
                ($0, resolvedCSS(for: SiteTransparencyRule(host: $0), transparent: true))
            })
    }

    package struct RendererStyles {
        package let defaults: [String: String]
        package let overrides: [String: String]
        package let opaqueHosts: [String]
    }

    package func rendererStyles(preferences: BrowserPreferences, isPrivate: Bool) -> RendererStyles? {
        guard !isPrivate else { return nil }
        let enabled = preferences.transparentWebContent
        let overrides = Dictionary(
            uniqueKeysWithValues: preferences.siteTransparencyRules.map { rule in
                (rule.host, resolvedCSS(for: rule, transparent: enabled))
            }
        )
        // An empty child override must still stop an active parent stylesheet.
        // Keep the no-style fast path when every rule is inactive.
        let active = enabled || overrides.values.contains { !$0.isEmpty }
        let opaqueHosts = preferences.siteTransparencyRules.filter { !enabled || !$0.enabled }.map(\.host)
        return RendererStyles(
            defaults: enabled ? defaultStyles : [:], overrides: active ? overrides : [:], opaqueHosts: opaqueHosts)
    }

    package static func parse(_ data: Data) throws -> SiteStyleCatalog {
        struct Source: Decodable {
            let website: [String: [String: String]]
            let mapping: [String: [String]]?
        }
        guard data.count <= SiteStyleUpdatePolicy.maximumCatalogSize else { throw CatalogError.invalid }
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
