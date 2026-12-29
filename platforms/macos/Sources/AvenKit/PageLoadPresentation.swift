import AppKit
import AvenBridge
import Combine
import Observation

// Preserve the workspace publisher for session consumers. AvenStore decides
// independently whether a change also invalidates every view in the window.
@propertyWrapper
public final class WorkspacePublication {
    @Published public var wrappedValue: Workspace
    public var projectedValue: Published<Workspace>.Publisher { $wrappedValue }

    public init(wrappedValue: Workspace) {
        self.wrappedValue = wrappedValue
    }
}

extension Workspace {
    // Check the result of Core's navigation rules, including for window mirrors.
    // A commit can also bind a profile, change the URL or resolve a pending tab.
    @MainActor func differsOnlyInPageContent(from previous: Workspace, id: UUID) -> Bool {
        guard let index = previous.tabLocation(id), let current = tabLocation(id), current == index else {
            return false
        }
        var expected = previous
        let updated = spaces[index.space].tabs[index.tab]
        let oldURL = previous.spaces[index.space].tabs[index.tab].url
        if oldURL != updated.url {
            // A local development URL can insert or remove a toolbar, changing pane layout.
            guard AvenStore.isLocalDevelopmentURL(oldURL) == AvenStore.isLocalDevelopmentURL(updated.url) else {
                return false
            }
            expected.spaces[index.space].tabs[index.tab].url = updated.url
        }
        expected.spaces[index.space].tabs[index.tab].title = updated.title
        expected.spaces[index.space].tabs[index.tab].faviconData = updated.faviconData
        if previous.tabNavigation?[id] != tabNavigation?[id] {
            if expected.tabNavigation == nil { expected.tabNavigation = [:] }
            expected.tabNavigation?[id] = tabNavigation?[id]
        }
        return self == expected
    }
}

@MainActor
@Observable
final class ReaderAvailability {
    var article: ReaderArticle?
}

@MainActor
@Observable
package final class PageLoadPresentation {
    package private(set) var progress: Double
    package private(set) var loading: Bool
    package private(set) var favicon: Data?
    private(set) var title: String
    package private(set) var url: URL?
    package private(set) var committedURL: URL?
    package private(set) var canGoBack = false
    package private(set) var canGoForward = false
    package private(set) var site: Site?
    package private(set) var protectionDocument: String?
    package private(set) var blockedAds: UInt = 0
    package private(set) var blockedTrackers: UInt = 0
    package private(set) var matches = 0
    package private(set) var activeMatch = 0
    package private(set) var extensions: NSArray?
    @ObservationIgnored private var windowState: WindowState?

    init(_ page: AVPage) {
        progress = page.loadingProgress
        loading = page.loading
        title = page.title
    }

    func updateRequiresWindowRefresh(_ page: AVPage, favicon: Data?) -> Bool {
        // Compare each group separately. For example a changing tracker
        // count should not invalidate the address, toolbar or tab label.
        let actions = Self.extensionSnapshot(page)
        let next = WindowState(page)
        let refresh = next == nil || windowState != next || actions == nil
        windowState = next
        if extensions != actions { extensions = actions }
        if url != page.url { url = page.url }
        if committedURL != page.committedURL { committedURL = page.committedURL }
        if canGoBack != page.canGoBack { canGoBack = page.canGoBack }
        if canGoForward != page.canGoForward { canGoForward = page.canGoForward }
        let status = Site(page)
        if site != status { site = status }
        if protectionDocument != page.profileDocument { protectionDocument = page.profileDocument }
        if blockedAds != page.blockedAds { blockedAds = page.blockedAds }
        if blockedTrackers != page.blockedTrackers { blockedTrackers = page.blockedTrackers }
        if matches != page.findMatchCount { matches = page.findMatchCount }
        if activeMatch != page.findActiveMatch { activeMatch = page.findActiveMatch }
        if loading != page.loading { loading = page.loading }
        if title != page.title { title = page.title }
        if self.favicon != favicon { self.favicon = favicon }
        let fraction = page.loadingProgress
        if progress != fraction { progress = fraction }
        return refresh
    }

    package struct Site: Equatable {
        let security: AVConnectionSecurity
        let certificate: Bool
        let zoom: Double
        let ignoresStyles: Bool

        @MainActor init(_ page: AVPage) {
            security = page.connectionSecurity
            certificate = page.hasCertificate
            zoom = page.zoomFactor
            ignoresStyles = page.ignoresSiteStyles
        }
    }

    private struct WindowState: Equatable {
        let muted: Bool

        @MainActor init?(_ page: AVPage) {
            guard page.failure == nil, page.permissionRequest == nil, (page.pdfController ?? nil) == nil,
                page.capturingCamera != true, page.capturingMicrophone != true,
                !page.audible, !page.meeting, !page.pictureInPicture, page.mediaKind == .none
            else { return nil }
            muted = page.audioMuted
        }
    }

    private static func extensionSnapshot(_ page: AVPage) -> NSArray? {
        // The engine creates new AppKit images for identical extension icons.
        // Compare their contents, retaining every other toolbar field.
        var actions = page.extensionActions
        for i in actions.indices {
            guard let icon = actions[i]["icon"] as? NSImage else { continue }
            guard let data = icon.tiffRepresentation else { return nil }
            actions[i]["icon"] = data
        }
        return actions as NSArray
    }
}
