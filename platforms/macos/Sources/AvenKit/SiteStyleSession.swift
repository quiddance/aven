import AvenBridge
import AvenCore
import Foundation

/// A preview belongs to one loaded document, never the engine-wide rules table.
@MainActor
package final class SiteStyleSession {
    package let tab: UUID
    package let host: String
    package let document: String
    package let original: SiteTransparencyRule?
    private let token = UUID().uuidString
    private var previewing = false
    private weak var page: AVPage?
    private let profile: UUID
    private let space: UUID

    package init?(store: AvenStore, host: String) {
        guard let id = store.selectedTab?.id, let profile = store.profile(forTab: id),
            let page = store.pageForDisplay(id), let document = page.profileDocument, !document.isEmpty,
            page.previewSiteStyle != nil
        else { return nil }
        self.tab = id
        self.host = host
        self.page = page
        self.document = document
        self.profile = profile
        self.space = store.space.id
        self.original = store.siteTransparencyRule(for: host)
        guard current(in: store) else { return nil }
    }

    package func current(in store: AvenStore) -> Bool {
        guard let page, page.canPreviewSiteStyle?(document: document, token: previewing ? token : nil) == true,
            !store.isPrivate, store.space.id == space, store.space.protection == nil,
            store.selectedTab?.id == tab, store.profile(forTab: tab) == profile,
            store.workspace.protectedSpace(forProfile: profile) == nil,
            store.pageForDisplay(tab) === page, !page.accessLocked, !page.ignoresSiteStyles,
            !page.loading, page.failure == nil, store.readerArticle == nil, store.librarySection == nil,
            !store.selectingScreenshotRegion, !store.commandBarPresented,
            page.profileDocument == document, let url = page.committedURL, page.url == url,
            SiteTransparencyRule.normalizedHost(url.absoluteString) == host,
            store.siteTransparencyRule(for: host) == original
        else { return false }
        return true
    }

    package func preview(_ draft: SiteTransparencyRule, in store: AvenStore) -> Bool {
        guard let rule = draft.normalized(), rule.host == host, current(in: store) else { return false }
        let enabled = store.preferences.transparentWebContent
        let css = store.styleUpdates.catalog.resolvedCSS(for: rule, transparent: enabled)
        guard
            page?.previewSiteStyle?(
                css, transparent: enabled && rule.enabled && !css.isEmpty, document: document, token: token) == true
        else { return false }
        previewing = true
        return true
    }

    package func stop() {
        guard previewing else { return }
        previewing = false
        _ = page?.previewSiteStyle?(nil, transparent: false, document: document, token: token)
    }
}
