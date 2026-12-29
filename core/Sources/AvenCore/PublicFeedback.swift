import Foundation

/// A draft belongs to one presentation. It never enters the workspace or diagnostics queue.
public struct PublicFeedback: Sendable {
    public enum Kind: String, Codable, Sendable { case bug, suggestion }
    public enum Platform: String, Codable, Sendable { case macos, windows, linux, ios, android }
    public enum State: Equatable, Sendable {
        case editing, sending, published(URL), invalid, limited, unavailable, uncertain
    }

    public static let endpoint = URL(string: "https://origin.aven.space/api/feedback/v1")!
    public static let issues = URL(string: "https://github.com/quiddance/aven/issues")!
    public static let security = URL(string: "https://github.com/quiddance/aven/security/advisories/new")!
    public static let titleLimit = 120
    public static let detailLimit = 3000

    // Local to the app, independent of profiles, Space changes and release versions.
    package static let sidebarDismissalKey = "publicFeedbackSidebarDismissed"

    package static func showsSidebarRow(dismissed: Bool, hasSpaceSidebar: Bool, protectedSpace: Bool) -> Bool {
        hasSpaceSidebar && !protectedSpace && !dismissed
    }

    public let version: String
    public let platform: Platform
    public private(set) var state: State = .editing
    public var kind: Kind = .bug { didSet { if oldValue != kind { edited() } } }
    public var title = "" { didSet { if oldValue != title { edited() } } }
    public var details = "" { didSet { if oldValue != details { edited() } } }
    public var consent = false

    public init(version: String?, platform: Platform) {
        self.platform = platform
        if let version, version.wholeMatch(of: #/[0-9]{1,5}(\.[0-9]{1,5}){1,3}/#) != nil {
            self.version = version
        } else {
            self.version = "Development"
        }
    }

    public static func available(privateWindow: Bool, protectedSpace: Bool) -> Bool {
        !privateWindow && !protectedSpace
    }

    private mutating func edited() {
        consent = false
        if state == .invalid { state = .editing }
    }

    public var valid: Bool {
        let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = details.trimmingCharacters(in: .whitespacesAndNewlines)
        return !heading.isEmpty && !text.isEmpty
            && title.utf16.count <= Self.titleLimit && details.utf16.count <= Self.detailLimit
            && !title.unicodeScalars.contains {
                $0.properties.generalCategory == .control || $0 == "\u{2028}" || $0 == "\u{2029}"
            }
            && !details.unicodeScalars.contains {
                $0.properties.generalCategory == .control && !["\n", "\r", "\t"].contains($0)
            }
    }

    public var canPublish: Bool {
        switch state {
        case .editing, .limited, .unavailable: consent && valid
        case .sending, .published, .invalid, .uncertain: false
        }
    }

    private struct Report: Encodable {
        let title: String
        let details: String
        let kind: Kind
        let version: String
        let platform: Platform
        let publish: Bool
    }

    public mutating func begin() -> Data? {
        guard canPublish else { return nil }
        let report = Report(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            details: details.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind, version: version, platform: platform, publish: consent)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let data = try? encoder.encode(report), data.count <= 16384 else {
            state = .invalid
            return nil
        }
        consent = false
        state = .sending
        return data
    }

    public mutating func finish(status: Int?, body: Data) {
        guard state == .sending else { return }
        struct Receipt: Decodable { let number: Int }
        switch status {
        case 201:
            guard body.count <= 1024, let receipt = try? JSONDecoder().decode(Receipt.self, from: body),
                receipt.number > 0, receipt.number <= 9_007_199_254_740_991
            else {
                state = .uncertain
                return
            }
            title = ""
            details = ""
            state = .published(Self.issues.appendingPathComponent(String(receipt.number)))
        case 400, 413, 415, 422: state = .invalid
        case 429: state = .limited
        case 404, 405, 503: state = .unavailable
        default: state = .uncertain
        }
    }
}
