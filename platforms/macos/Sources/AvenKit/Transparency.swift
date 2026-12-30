import AvenCore
import Foundation

public typealias SiteTransparencyRule = AvenCore.SiteTransparencyRule
public typealias SiteCleanupFeature = AvenCore.SiteCleanupFeature

public enum TransparencyCatalog {
    public static let baseCSS = SiteStyleCatalog.baseCSS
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
        SiteStyleCatalog.css(for: host, in: styles)
    }
}

extension AvenStore {
    public func setSiteTransparency(_ rule: SiteTransparencyRule) throws {
        guard let rule = rule.normalized() else { throw WorkspaceError.invalid }
        guard !isPrivate else { return }
        updatePreferences {
            $0.siteTransparencyRules.removeAll { $0.host == rule.host }
            $0.siteTransparencyRules.append(rule)
        }
    }

    public func removeSiteTransparency(_ host: String) {
        updatePreferences { $0.siteTransparencyRules.removeAll { $0.host == host } }
    }

    public func siteTransparencyRule(for host: String) -> SiteTransparencyRule? {
        preferences.siteTransparencyRule(for: host)
    }

    func refreshTransparency() {
        guard let styles = styleUpdates.catalog.rendererStyles(preferences: preferences, isPrivate: isPrivate)
        else { return }
        #if AVEN_FOLIO_SHARING
            // Only the configured viewer can opt into anonymous online summaries.
            var rules = styles.overrides
            var opaque = styles.opaqueHosts
            #if AVEN_FOLIO_DISTRIBUTION
                let hosts = [FolioEndpoints.viewer?.host].compactMap { $0 }
            #else
                let hosts = ["aven.space", "127.0.0.1"]
            #endif
            for host in hosts {
                let css = rules[host] ?? styles.defaults[host] ?? ""
                if css.isEmpty { opaque.append(host) }
                rules[host] =
                    css + "\n[data-aven-folio-viewer] { --aven-online-v1: 1 !important }"
                    + "\n[data-aven-folio-viewer] #aven-folio-download { display: none !important }"
            }
            engine?.setTransparencyStyles(styles.defaults, overrides: rules, opaqueHosts: opaque)
        #else
            engine?.setTransparencyStyles(styles.defaults, overrides: styles.overrides, opaqueHosts: styles.opaqueHosts)
        #endif
    }
}
