import Foundation

/// Evidence from one local scan. Missing optional files are normal in a usable profile.
package enum BrowserImportIssue: Sendable, Hashable {
    case missingFolder, unsupportedLayout, noData, accessDenied, linked, oversized, tooManyProfiles, unreadable,
        unreadableExport

    package static func resolve(_ issues: Set<Self>, hasData: Bool) -> Self? {
        guard !hasData else { return nil }
        return [
            .tooManyProfiles, .unreadableExport, .accessDenied, .linked, .unreadable, .oversized, .missingFolder,
            .unsupportedLayout,
        ]
        .first(where: issues.contains) ?? .noData
    }
}

extension BrowserProfileSelection {
    /// Chromium profile names are only hints. Callers limit lookup to the
    /// directories actually present in the current authorized selection.
    package static func profileNames(_ state: Data?) -> [String: String] {
        guard let state, state.count <= 8 * 1024 * 1024,
            let object = try? JSONSerialization.jsonObject(with: state) as? [String: Any],
            let profile = object["profile"] as? [String: Any],
            let cache = profile["info_cache"] as? [String: [String: Any]]
        else { return [:] }
        return cache.compactMapValues { $0["name"] as? String }
    }

    package static func profileLabel(_ name: String?, fallback: String, id: String) -> String {
        let label = String((name ?? fallback).trimmingCharacters(in: .whitespacesAndNewlines).prefix(256))
        return label.isEmpty || label.contains("\0") ? id : label
    }

    /// Each binding has already been verified to name the same directory on this volume.
    /// If multiple sidebar IDs conflict, only an exact spelling may claim that store.
    package static func chromiumBinding(standard: String, spelling: String, bindings: [String]) -> String? {
        if bindings.isEmpty { return standard }
        if bindings.count == 1 { return bindings.first }
        return bindings.contains(spelling) ? spelling : nil
    }

    /// A candidate only. The filesystem must confirm the standard spelling selects this exact entry.
    package static func standardChromiumName(_ entry: String) -> String? {
        guard entry.utf8.count <= 256, entry.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        let lower = entry.lowercased()
        if lower == "default" { return "Default" }
        let suffix = lower.dropFirst(8)
        guard lower.hasPrefix("profile "), !suffix.isEmpty, suffix.allSatisfy({ $0.isNumber }) else { return nil }
        return "Profile " + suffix
    }
}

/// An explicit export can be reviewed without reading a protected browser folder.
package enum BrowserImportRead: Sendable {
    case awaitFolder, exportOnly, local

    package static func plan(requiresSelection: Bool, hasSelection: Bool, hasExport: Bool) -> Self {
        if !requiresSelection || hasSelection { return .local }
        return hasExport ? .exportOnly : .awaitFolder
    }
}

/// Interpret evidence only within the user's selection. Never infer permission to read its parent.
package enum BrowserFolderLayout: Sendable {
    case container, data, profiles, profile

    package enum Family { case chromium, opera, arc, dia, firefox, zen, safari }

    package static let chromiumFiles = [
        "Bookmarks", "History", "Login Data", "Login Data For Account", "Cookies", "Network/Cookies",
        "Preferences", "Secure Preferences",
    ]

    package static func reserved(_ name: String) -> Bool {
        ["guest profile", "system profile"].contains(name.lowercased())
    }

    /// A lone generic filename needs stronger evidence outside a configured browser directory.
    /// Never open credential stores to validate a profile.
    package static func chromiumProfile(
        chrome: Bool = false, file: (String) -> Bool, history: () -> Bool, json: (String) -> Data?
    ) -> Bool {
        let names = chrome ? chromiumFiles + [ChromeBookmarkStore.account.rawValue] : chromiumFiles
        let markers = names.filter(file)
        guard let first = markers.first else { return false }
        if markers.count > 1 { return true }
        switch first {
        case "History": return history()
        case "Bookmarks", ChromeBookmarkStore.account.rawValue, "Preferences", "Secure Preferences":
            guard let data = json(first),
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return false }
            return ChromeBookmarkStore(rawValue: first) != nil
                ? object["roots"] is [String: Any] : object["extensions"] is [String: Any]
        default: return true
        }
    }

    package static func identify(
        _ family: Family, name: String, directory: (String) -> Bool, file: (String) -> Bool,
        isChromiumProfile: () -> Bool, hasChromiumProfiles: () -> Bool
    ) -> Self? {
        switch family {
        case .safari:
            return file("Bookmarks.plist") ? .data : nil
        case .firefox, .zen:
            if file("places.sqlite") || file("cookies.sqlite")
                || (family == .zen && (file("zen-sessions.jsonlz4") || file("zen-sessions-backup/clean.jsonlz4")))
            {
                return .profile
            }
            if directory("Profiles") { return .data }
            return name.lowercased() == "profiles" ? .profiles : nil
        case .chromium, .opera, .arc, .dia:
            guard !reserved(name), name.lowercased() != "network" else { return nil }
            if family == .arc && file("StorableSidebar.json") { return .container }
            if (family == .arc || family == .dia) && directory("User Data") { return .container }
            if isChromiumProfile() { return family == .opera ? .data : .profile }
            return hasChromiumProfiles() ? .data : nil
        }
    }
}
