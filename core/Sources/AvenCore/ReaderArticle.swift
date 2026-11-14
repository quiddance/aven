import Foundation

public struct ReaderArticle: Equatable, Sendable {
    public struct Block: Equatable, Sendable {
        public let text: String
        public let isHeading: Bool
    }

    public let tabID: UUID
    public let sourceURL: URL
    public let title: String
    public let blocks: [Block]

    package init?(tabID: UUID, sourceURL: URL, fallbackTitle: String, snapshot: [String: Any]) {
        guard let rows = snapshot["blocks"] as? [[String: Any]], (1...400).contains(rows.count) else { return nil }
        var total = 0
        var blocks = [Block]()
        for row in rows {
            guard let text = row["text"] as? String, !text.isEmpty, text.utf8.count <= 16_000 else { return nil }
            total += text.utf8.count
            guard total <= 640_000 else { return nil }
            blocks.append(Block(text: text, isHeading: row["heading"] as? Bool == true))
        }
        let title = (snapshot["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = String((title.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackTitle).prefix(512))
        self.tabID = tabID
        self.sourceURL = sourceURL
        self.blocks = blocks
    }
}
