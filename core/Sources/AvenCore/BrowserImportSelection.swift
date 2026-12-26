import Foundation

/// The effective selection after filtering unavailable categories and extension choices.
package struct BrowserImportSelection: Equatable, Sendable {
    package let source: String
    package let service: String?
    package let categories: [BrowserImportCategory]
    package let extensions: Set<String>
    package let copySettings: Bool
    package let diaPins: Set<UUID>
    package let diaProfiles: [UUID: String]

    package init(
        source: String, service: String?, available: [BrowserImportCategory], selected: Set<BrowserImportCategory>,
        eligibleExtensions: Set<String>, checkedExtensions: Set<String>, copySettings: Bool, diaPins: Set<UUID>,
        diaProfiles: [UUID: String] = [:]
    ) {
        self.source = source
        self.service = service
        let ids = selected.contains(.extensions) ? eligibleExtensions.intersection(checkedExtensions) : []
        let categories = available.filter { selected.contains($0) && ($0 != .extensions || !ids.isEmpty) }
        self.categories = categories
        extensions = categories.contains(.extensions) ? ids : []
        self.copySettings = !extensions.isEmpty && copySettings
        self.diaPins = categories.contains(.spaces) ? diaPins : []
        self.diaProfiles = categories.contains(.spaces) ? diaProfiles : [:]
    }

    package var protectedCategories: [BrowserImportCategory] {
        service == nil ? [] : categories.filter(\.requiresCredentialAuthorization)
    }

    package var remaining: [BrowserImportCategory] {
        categories.filter { !protectedCategories.contains($0) }
    }
}
