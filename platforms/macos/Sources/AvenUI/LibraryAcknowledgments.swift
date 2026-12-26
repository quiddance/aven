import AvenKit
import Foundation

enum LibraryAcknowledgments {
    static let guide = URL(string: "https://github.com/quiddance/aven/blob/main/docs/RELINKING.md")!

    static func release(in resources: URL?, nightly: Bool = BrowserDistribution.isNightly()) -> URL? {
        guard
            let marker = resources?.appendingPathComponent("Libraries/version.txt"),
            let version = try? String(contentsOf: marker, encoding: .utf8).trimmingCharacters(in: .newlines),
            version.range(of: #"\A[0-9]+\.[0-9]+\.[0-9]+\z"#, options: .regularExpression) != nil
        else { return nil }
        let target = nightly ? "macos-nightly" : "macos"
        return URL(string: "https://github.com/quiddance/aven/releases/tag/\(target)/v\(version)")
    }
}
