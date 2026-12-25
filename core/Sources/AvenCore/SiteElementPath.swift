import Foundation

/// A structural path from the top-level body. No page text, IDs, classes or attributes
/// are copied into the stylesheet. Checking both ends rejects changed sibling counts.
public struct SiteElementPath: Codable, Equatable, Hashable, Sendable {
    public let selector: String
    package var label: String {
        String(selector.split(separator: ">").last?.prefix { $0 != ":" } ?? "")
    }

    package init?(_ path: String) {
        guard path.utf8.count <= 1_024 else { return nil }
        let parts = path.split(separator: ">", omittingEmptySubsequences: false)
        guard (2...21).contains(parts.count), parts.first == "body" else { return nil }
        let segment = #/[a-z][a-z0-9-]{0,39}:nth-child\([1-9][0-9]{0,4}\):nth-last-child\([1-9][0-9]{0,4}\)/#
        for part in parts.dropFirst() {
            guard part.wholeMatch(of: segment) != nil else { return nil }
        }
        selector = path
    }

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        guard let path = Self(try value.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Invalid element path")
        }
        self = path
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(selector)
    }
}
