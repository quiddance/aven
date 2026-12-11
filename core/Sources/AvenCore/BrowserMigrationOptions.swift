import Foundation

public struct BrowserMigrationOptions: Equatable, Sendable {
    public var blockAds = true
    public var blockTrackers = true
    public var searchEngine: SearchEngine = .duckDuckGo
    public init() {}
}
