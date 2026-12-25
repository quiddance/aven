import Foundation

/// Stable local engine identifier. New drivers register identifiers without changing AvenCore.
public struct BrowserEngine: RawRepresentable, Codable, Hashable, Sendable, Comparable {
    public let rawValue: String
    public static let chromium = BrowserEngine(rawValue: "chromium")!
    public static let webKit = BrowserEngine(rawValue: "webKit")!

    public init?(rawValue: String) {
        guard (1...64).contains(rawValue.utf8.count),
            rawValue.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        else { return nil }
        self.rawValue = rawValue
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public static var platformDefault: Self {
        #if os(iOS)
            .webKit
        #else
            .chromium
        #endif
    }
}

@MainActor
public protocol BrowserDriver {
    associatedtype Page

    var engine: BrowserEngine { get }
    func createPage(_ id: UUID, profile: UUID, completion: @escaping (Page?, String?) -> Void)
    func closePage(_ id: UUID)
}
