import Foundation

public enum BrowserEngine: String, Sendable {
    case chromium, webKit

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
