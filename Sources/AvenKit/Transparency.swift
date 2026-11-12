import Foundation

public struct SiteTransparencyRule: Codable, Equatable, Identifiable, Sendable {
    public var host: String
    public var enabled: Bool
    public var css: String
    public var cleanup: [String: Bool]
    public var id: String { host }

    public init(host: String, enabled: Bool = true, css: String = "", cleanup: [String: Bool] = [:]) {
        self.host = host
        self.enabled = enabled
        self.css = css
        self.cleanup = cleanup
    }

    private enum CodingKeys: String, CodingKey { case host, enabled, css, cleanup }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        host = try values.decode(String.self, forKey: .host)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        css = try values.decode(String.self, forKey: .css)
        cleanup = try values.decodeIfPresent([String: Bool].self, forKey: .cleanup) ?? [:]
    }

    var hasValidContent: Bool {
        css.utf8.count <= 100_000 && cleanup.count <= 256
            && cleanup.keys.allSatisfy { !$0.isEmpty && $0.utf8.count <= 512 }
    }

    public func cleanupEnabled(_ feature: SiteCleanupFeature, defaultEnabled: Bool) -> Bool {
        if let value = cleanup[feature.preferenceID] ?? cleanup[feature.id] { return value }
        // Older records included the caption in the key; caption edits must preserve the choice.
        return cleanup.first {
            $0.key.components(separatedBy: "$")[0].trimmingCharacters(in: .whitespaces) == feature.preferenceID
        }?.value
            ?? defaultEnabled
    }

    public static func normalizedHost(_ input: String) -> String? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !input.isEmpty, !input.contains(where: { $0.isWhitespace }),
            let parts = URLComponents(string: input.contains("://") ? input : "https://" + input),
            ["http", "https"].contains(parts.scheme), parts.user == nil, parts.password == nil,
            let host = parts.host, !host.isEmpty,
            host.range(of: "^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$", options: .regularExpression) != nil,
            !host.contains("..")
        else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

public struct SiteCleanupFeature: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let css: String
    public var preferenceID: String { id.components(separatedBy: "$")[0].trimmingCharacters(in: .whitespaces) }

    public var title: String {
        var title = id.components(separatedBy: "$")[0].trimmingCharacters(in: .whitespaces)
        if let dash = title.firstIndex(of: "-") { title = String(title[title.index(after: dash)...]) }
        title = title.replacingOccurrences(of: "-", with: " ")
        if title.lowercased().hasPrefix("no ") { title = "Hide " + title.dropFirst(3) }
        return title.prefix(1).uppercased() + title.dropFirst()
    }

    public var detail: String? {
        guard let separator = id.firstIndex(of: "$") else { return nil }
        return id[id.index(after: separator)...].trimmingCharacters(in: .whitespaces)
    }
}

public enum TransparencyCatalog {
    public static let baseCSS = "html, body { background: transparent !important; }"
    private static var bundle: Bundle {
        let packaged = (Bundle.main.resourceURL?.appendingPathComponent("Aven_AvenKit.bundle")).flatMap {
            Bundle(url: $0)
        }
        return packaged ?? Bundle.module
    }
    public static let styles: [String: String] = {
        guard let url = bundle.url(forResource: "transparency", withExtension: "json", subdirectory: "Resources"),
            let data = try? Data(contentsOf: url),
            let styles = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return styles
    }()

    public static let cleanup: [String: [SiteCleanupFeature]] = {
        guard let url = bundle.url(forResource: "cleanup", withExtension: "json", subdirectory: "Resources"),
            let data = try? Data(contentsOf: url),
            let features = try? JSONDecoder().decode([String: [SiteCleanupFeature]].self, from: data)
        else { return [:] }
        return features
    }()

    public static let bundled = SiteStyleCatalog(styles: styles, cleanup: cleanup)
    public static var defaultStyles: [String: String] { bundled.defaultStyles }

    public static func cleanupFeatures(for host: String) -> [SiteCleanupFeature] {
        bundled.cleanupFeatures(for: host)
    }

    public static func resolvedCSS(for rule: SiteTransparencyRule, transparent: Bool) -> String {
        bundled.resolvedCSS(for: rule, transparent: transparent)
    }

    public static func css(for host: String, in styles: [String: String] = styles) -> String? {
        var candidate = host
        while !candidate.isEmpty {
            if let css = styles[candidate] { return css }
            guard let dot = candidate.firstIndex(of: ".") else { break }
            candidate = String(candidate[candidate.index(after: dot)...])
        }
        return nil
    }
}

extension AvenStore {
    public func setSiteTransparency(_ rule: SiteTransparencyRule) throws {
        guard let host = SiteTransparencyRule.normalizedHost(rule.host), rule.hasValidContent else {
            throw WorkspaceError.invalid
        }
        updatePreferences {
            $0.siteTransparencyRules.removeAll { $0.host == host }
            $0.siteTransparencyRules.append(
                SiteTransparencyRule(host: host, enabled: rule.enabled, css: rule.css, cleanup: rule.cleanup))
        }
    }

    public func removeSiteTransparency(_ host: String) {
        updatePreferences { $0.siteTransparencyRules.removeAll { $0.host == host } }
    }

    public func siteTransparencyRule(for host: String) -> SiteTransparencyRule? {
        preferences.siteTransparencyRules.filter { host == $0.host || host.hasSuffix("." + $0.host) }
            .max { $0.host.count < $1.host.count }
    }

    func refreshTransparency() {
        guard !isPrivate else { return }
        let enabled = preferences.transparentWebContent
        let catalog = styleUpdates.catalog
        let overrides = Dictionary(
            uniqueKeysWithValues: preferences.siteTransparencyRules.map { rule in
                (rule.host, catalog.resolvedCSS(for: rule, transparent: enabled))
            }
        ).filter { enabled || !$0.value.isEmpty }
        let opaqueHosts = preferences.siteTransparencyRules.filter { !enabled || !$0.enabled }.map(\.host)
        engine?.setTransparencyStyles(
            enabled ? catalog.defaultStyles : [:], overrides: overrides, opaqueHosts: opaqueHosts)
    }
}
