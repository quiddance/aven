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
            return allCases.map { ["name": $0.displayName, "keyword": $0.keyword] }
        }
        return engines.map { engine in
            guard engine["keyword"]?.lowercased() == SearchEngine.bing.keyword,
                engine["name"] == SearchEngine.bing.rawValue
            else { return engine }
            var choice = engine
            choice["name"] = SearchEngine.bing.displayName
            return choice
        }
    }
}
