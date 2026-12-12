import Foundation

public struct BrowserImportProgress: Sendable {
    public enum Item: Hashable, Sendable {
        case category(BrowserImportCategory), setup

        public var title: String {
            switch self {
            case .category(.spaces): "Spaces & tabs"
            case .category(let category): category.rawValue
            case .setup: "Browser preferences"
            }
        }
    }

    public enum Event: Sendable {
        case started(Item), finished(Item, failed: Bool)
        case authorizing([BrowserImportCategory]), authorized([BrowserImportCategory], granted: Bool)
    }

    public struct Row: Identifiable, Sendable {
        public let id: Item
        public let total: Int
        public var finished = 0
        public var failures = 0
        public var active = false
        public var authorizing = false
        public var complete: Bool { finished == total }
    }

    public private(set) var rows: [Row]

    public init(work: [(BrowserImportCategory, Int)], setup: Bool = false) {
        var seen = Set<BrowserImportCategory>()
        rows = work.compactMap { category, count in
            count > 0 && seen.insert(category).inserted ? Row(id: .category(category), total: count) : nil
        }
        if setup { rows.append(Row(id: .setup, total: 1)) }
    }

    public mutating func receive(_ event: Event) {
        switch event {
        case .started(let item):
            guard let index = rows.firstIndex(where: { $0.id == item }), !rows[index].complete else { return }
            rows[index].active = true
        case .finished(let item, let failed):
            guard let index = rows.firstIndex(where: { $0.id == item }), rows[index].active else { return }
            rows[index].active = false
            rows[index].finished = min(rows[index].total, rows[index].finished + 1)
            if failed { rows[index].failures += 1 }
        case .authorizing(let categories):
            for index in rows.indices
            where categories.contains(where: { rows[index].id == .category($0) }) && !rows[index].complete {
                rows[index].active = true; rows[index].authorizing = true
            }
        case .authorized(let categories, let granted):
            for index in rows.indices
            where categories.contains(where: { rows[index].id == .category($0) }) && rows[index].authorizing {
                rows[index].active = false; rows[index].authorizing = false
                if !granted { rows[index].finished = rows[index].total; rows[index].failures = rows[index].total }
            }
        }
    }
}
