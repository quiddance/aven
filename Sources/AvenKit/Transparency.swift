import AvenCore
import Foundation

public typealias SiteTransparencyRule = AvenCore.SiteTransparencyRule
public typealias SiteCleanupFeature = AvenCore.SiteCleanupFeature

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
