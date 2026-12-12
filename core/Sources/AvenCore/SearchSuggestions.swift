import Foundation

public enum SearchSuggestions {
    public static func parse(_ data: Data) -> [String] {
        guard data.count <= 1_048_576 else { return [] }
        let prefix = Data(")]}'".utf8)
        let payload = data.starts(with: prefix) ? Data(data.dropFirst(prefix.count)) : data
        guard let json = try? JSONSerialization.jsonObject(with: payload) else { return [] }
        let values: [String]
        if let rows = json as? [[String: Any]] {
            values = rows.compactMap { $0["phrase"] as? String }
        } else if let rows = json as? [Any], rows.count > 1 {
            values = rows[1] as? [String] ?? []
        } else {
            return []
        }
        var seen = Set<String>()
        return Array(values.filter { !$0.isEmpty && $0.count <= 500 && seen.insert($0).inserted }.prefix(5))
    }
}
