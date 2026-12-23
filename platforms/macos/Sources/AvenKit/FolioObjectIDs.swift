import Foundation

/// Canvas handles may be reused after a deletion. Keep only live bindings on
/// each committed change, including changes made offline between publications.
package struct FolioObjectIDs: Codable, Equatable {
    package var keys: [String: String]
    package init(keys: [String: String] = [:]) { self.keys = keys }

    private struct Page: Decodable {
        struct Item: Decodable { let id: UInt32 }
        struct Drawing: Decodable { let rectangles: [Item]; let connectors: [Item] }
        struct Group: Decodable { let members: [UInt32] }
        let drawing: Drawing
        let groups: [Group]?
    }

    package static func group(_ ids: [UInt32]) -> String {
        "group/" + ids.sorted().map(String.init).joined(separator: "/")
    }

    package func reconciled(with drawing: Data) -> Self {
        guard let page = try? JSONDecoder().decode(Page.self, from: drawing) else { return Self() }
        var live = [String: String]()
        func retain(_ key: String) { live[key] = keys[key] ?? UUID().uuidString }
        for item in page.drawing.rectangles { retain(String(item.id)) }
        for item in page.drawing.connectors { retain(String(item.id)) }
        for group in page.groups ?? [] { retain(Self.group(group.members)) }
        return Self(keys: live)
    }
}
