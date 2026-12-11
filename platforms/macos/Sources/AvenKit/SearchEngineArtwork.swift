import Foundation

public enum SearchEngineArtwork {
    private static let paths: [String: [[Double]]] = {
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("Aven_AvenKit.bundle")
        let bundle = packaged.flatMap { Bundle(url: $0) } ?? Bundle.module
        guard let url = bundle.url(forResource: "SearchEngineIcons", withExtension: "json", subdirectory: "Resources"),
            let data = try? Data(contentsOf: url)
        else { return [:] }
        return (try? JSONDecoder().decode([String: [[Double]]].self, from: data)) ?? [:]
    }()

    public static func commands(for engine: SearchEngine) -> [[Double]]? { paths[engine.keyword] }
}
