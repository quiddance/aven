import Foundation

public enum AvenIconCatalog {
    private static var bundle: Bundle {
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("Aven_AvenKit.bundle")
        return packaged.flatMap { Bundle(url: $0) } ?? Bundle.module
    }
    private struct Entry: Decodable {
        let source: String
        let weight: String
    }
    private struct Catalog: Decodable {
        let icons: [String: Entry]
        let paths: [String: [[Double]]]
    }
    private static let catalog: Catalog? = {
        guard let url = bundle.url(forResource: "AvenIcons", withExtension: "json", subdirectory: "Resources"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Catalog.self, from: data)
    }()

    public static var names: [String] { catalog?.icons.keys.sorted() ?? [] }

    public static func commands(for name: String, bold: Bool = false) -> [[Double]]? {
        guard let catalog, let entry = catalog.icons[name] else { return nil }
        let weight = entry.weight == "fill" ? "fill" : bold ? "bold" : entry.weight
        return catalog.paths["\(entry.source)/\(weight)"]
    }
}
