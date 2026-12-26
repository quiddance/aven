import AvenCore
import Foundation

/// Read-only review metadata. Credentials and extension databases are not opened for a preview.
public struct BrowserImportPreview: Sendable {
    public struct Bookmarks: Sendable {
        public let pins: Int
        public let folders: Int
        public let hasNestedFolders: Bool

        package let chromeStores: Set<ChromeBookmarkStore>

        init(_ summaries: [BookmarkImport.Summary], chromeStores: Set<ChromeBookmarkStore> = []) {
            self.chromeStores = chromeStores
            pins = summaries.reduce(0) { $0 + $1.pins }
            folders = summaries.reduce(0) { $0 + $1.folders }
            hasNestedFolders = summaries.contains(where: \.hasNestedFolders)
        }
    }
    public struct Space: Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let symbol: String
        public let profile: String
        public let profileID: String
        public let essentials: Int
        public let pins: Int
        public let tabs: Int
        public let folders: Int

        init(_ source: BrowserOrganizationImport.Space, profile: String) {
            id = source.space.id
            name = source.space.name
            symbol = source.space.symbol
            self.profile = profile
            profileID = source.profile
            let counts = BrowserSpaceCounts(source.space)
            essentials = counts.essentials
            pins = counts.pins
            tabs = counts.tabs
            folders = counts.folders
        }
    }

    public struct Extension: Identifiable, Sendable {
        public let id: String
        public let name: String
        public let profile: String
        public let profileID: String
        public let disabled: Bool
        public let unavailableReason: String?
        public let icon: Data?
    }

    package var eligibleExtensionIDs: Set<String> {
        Set(extensions.lazy.filter { $0.unavailableReason == nil }.map(\.id))
    }

    public let source: String
    public let createsProfiles: Bool
    public let spaces: [Space]
    package let diaPinReview: DiaPinReview?
    public let extensions: [Extension]
    public let profiles: [LocalBrowserImport.Category: [String]]
    public let bookmarks: Bookmarks?
    public let issues: [String]
    package let diaProfileReview: DiaProfileReview?
    public var profileNotice: String? { diaProfileReview?.explanation }
    public let skippedOrganizationItems: Int
}

extension LocalBrowserImport {
    package func selection(
        preview: BrowserImportPreview, categories: Set<Category>, extensions: Set<String>, copySettings: Bool,
        diaPins: Set<UUID>, diaProfiles: [UUID: String] = [:]
    ) -> BrowserImportSelection {
        BrowserImportSelection(
            source: name, service: credentialKeychainService, available: self.categories, selected: categories,
            eligibleExtensions: preview.eligibleExtensionIDs, checkedExtensions: extensions,
            copySettings: copySettings, diaPins: diaPins,
            diaProfiles: preview.diaProfileReview?.validated(diaProfiles) ?? [:])
    }

    public func preview() -> BrowserImportPreview {
        let chromium = arc ?? chrome
        let organization = chromium?.layout ?? zen?.organization
        let names = Dictionary(
            uniqueKeysWithValues:
                chromium?.profiles.map { ($0.id, $0.name) } ?? zen?.profiles.map { ($0.id, $0.name) } ?? [])
        let spaces =
            organization?.spaces.map { BrowserImportPreview.Space($0, profile: names[$0.profile] ?? $0.profile) } ?? []
        var profiles = [Category: [String]]()
        for category in categories {
            if category == .spaces {
                profiles[category] = organization?.profileIDs.compactMap { names[$0] } ?? []
            } else if let chromium {
                profiles[category] = chromium.profiles.filter {
                    category == .extensions ? !$0.extensions.isEmpty : !($0.files[category] ?? []).isEmpty
                }.map(\.name)
            } else if let zen {
                profiles[category] = zen.profiles.filter { $0.files[category] != nil }.map(\.name)
            } else {
                profiles[category] = [name]
            }
        }
        var iconBytes = 0
        let extensions: [BrowserImportPreview.Extension] =
            chromium?.profiles.flatMap { profile in
                profile.extensions.map { item in
                    let icon = item.previewIcon(byteLimit: 4 * 1024 * 1024 - iconBytes)
                    iconBytes += icon?.count ?? 0
                    return BrowserImportPreview.Extension(
                        id: "\(profile.id)/\(item.id)", name: item.name, profile: profile.name, profileID: profile.id,
                        disabled: item.disabled, unavailableReason: item.unavailableReason, icon: icon)
                }
            } ?? []
        var issues = [chromium?.organizationIssue ?? zen?.organizationIssue].compactMap { $0 }
        var counts = BrowserImportPreview.Bookmarks([])
        var bookmarksReadable = categories.contains(.bookmarks)
        if let chromium, chromium.isChrome {
            var summaries = [BookmarkImport.Summary]()
            var stores = Set<ChromeBookmarkStore>()
            for profile in chromium.profiles {
                guard let result = profile.chromeBookmarks?.read() else { continue }
                stores.formUnion(result.included)
                if let tree = result.bookmarks {
                    summaries.append(tree.preview(in: AvenSpace(name: "Preview", profileID: UUID())))
                }
                for failure in result.failures {
                    issues.append("\(profile.name) — \(failure.previewWarning)")
                }
            }
            counts = .init(summaries, chromeStores: stores)
            bookmarksReadable = !summaries.isEmpty
        } else if bookmarksReadable {
            do {
                var summaries = [BookmarkImport.Summary]()
                if let chromium {
                    for profile in chromium.profiles {
                        guard let file = profile.files[.bookmarks]?.first else { continue }
                        let imported = try chromium.readBookmarks(file)
                        summaries.append(imported.preview(in: AvenSpace(name: "Preview", profileID: UUID())))
                    }
                } else if let zen {
                    for profile in zen.profiles {
                        guard let file = profile.files[.bookmarks] else { continue }
                        let imported = try Self.geckoBookmarks(file)
                        summaries.append(imported.preview(in: AvenSpace(name: "Preview", profileID: UUID())))
                    }
                } else if case .bookmarks(let imported) = try read(.bookmarks) {
                    summaries.append(imported.preview(in: AvenSpace(name: "Preview", profileID: UUID())))
                }
                counts = .init(summaries)
            } catch {
                bookmarksReadable = false
                issues.append(
                    "Bookmarks couldn’t be previewed. You can still try importing them, or return and choose a different source."
                )
            }
        }
        return BrowserImportPreview(
            source: name, createsProfiles: chromium != nil || zen != nil,
            spaces: spaces, diaPinReview: chromium?.diaPinReview, extensions: extensions, profiles: profiles,
            bookmarks: bookmarksReadable ? counts : nil,
            issues: issues, diaProfileReview: chromium?.diaProfileReview,
            skippedOrganizationItems: organization?.skipped ?? 0
        )
    }
}
