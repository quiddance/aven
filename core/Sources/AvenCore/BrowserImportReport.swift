import Foundation

public struct BrowserImportReport: Sendable {
    public struct Row: Sendable {
        public enum Outcome: Sendable {
            case imported(Int, skipped: Int)
            case organization(spaces: Int, tabs: Int, skipped: Int)
            case failed(String)
        }

        public let category: BrowserImportCategory
        public let outcome: Outcome
        public let title: String?
        public let detail: String?

        package init(
            _ category: BrowserImportCategory, _ outcome: Outcome, title: String? = nil, detail: String? = nil
        ) {
            self.category = category
            self.outcome = outcome
            self.title = title
            self.detail = detail
        }

        public var failed: Bool {
            if case .failed = outcome { return true }
            return false
        }

        public var hasImportedData: Bool {
            switch outcome {
            case .imported(let count, _): count > 0
            case .organization(let spaces, let tabs, _): spaces > 0 || tabs > 0
            case .failed: false
            }
        }
    }

    public struct Profile: Identifiable, Sendable {
        public let id: String
        public let name: String
        public let rows: [Row]

        package init(id: String, name: String, rows: [Row]) {
            self.id = id
            self.name = name
            self.rows = rows
        }
    }

    public let source: String
    public var profilesCreated = 0
    public var rows = [Row]()
    public var profiles = [Profile]()
    public var failure: String?
    package var destinationProfiles: [UUID] = []

    package init(source: String) { self.source = source }

    public var hasFailures: Bool { failure != nil || allRows.contains(where: \.failed) }
    public var hasImportedData: Bool { allRows.contains(where: \.hasImportedData) }
    private var allRows: [Row] { rows + profiles.flatMap(\.rows) }
}
