public enum BrowserImportCategory: String, CaseIterable, Sendable {
    case spaces = "Spaces, Favorites, Pins & Tabs"
    case bookmarks = "Bookmarks"
    case history = "History"
    case passwords = "Saved Passwords"
    case cookies = "Cookies"
    case extensions = "Extensions"
}

extension BrowserImportCategory {
    public var selectedByDefault: Bool { self != .passwords && self != .cookies && self != .extensions }
    public var requiresCredentialAuthorization: Bool { self == .passwords || self == .cookies }

    public static func selected(_ selection: [Self], available: [Self]) -> [Self] {
        available.filter(selection.contains)
    }
}
