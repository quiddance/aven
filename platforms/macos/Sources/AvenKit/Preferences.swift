import AvenCore

public typealias SearchEngine = AvenCore.SearchEngine
public typealias ProfilePreferences = AvenCore.ProfilePreferences
public typealias TrafficMatch = AvenCore.TrafficMatch
public typealias TrafficRule = AvenCore.TrafficRule
public typealias QuickViewHoverModifier = AvenCore.QuickViewHoverModifier
public typealias BrowserPreferences = AvenCore.BrowserPreferences
public typealias GlanceRecord = AvenCore.GlanceRecord

extension SearchEngine {
    /// Chromium can supply regional defaults in addition to Aven's own list.
    package static func profileChoices(in snapshot: [String: Any]) -> [[String: String]] {
        guard let engines = snapshot["searchEngines"] as? [[String: String]] else {
            return allCases.map { ["name": $0.rawValue, "keyword": $0.keyword] }
        }
        return engines.filter { engine in
            guard let keyword = engine["keyword"]?.lowercased() else { return false }
            return keyword != "bing.com" && !keyword.hasSuffix(".bing.com")
        }
    }
}
