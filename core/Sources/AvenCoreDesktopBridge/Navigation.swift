import AvenCore
import Foundation

@c(aven_core_resolve_navigation)
public func resolveNavigation(
    _ input: UnsafePointer<CChar>?, _ kind: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    guard let kind else { return nil }
    kind.pointee = 0
    guard let input, let text = String(validatingCString: input),
        let destination = desktopNavigation(text, searchEngine: .duckDuckGo)
    else { return nil }
    switch destination {
    case .page(let url):
        kind.pointee = 1
        return copyString(url.absoluteString)
    case .search(let url):
        kind.pointee = 2
        return copyString(url.absoluteString)
    case .application:
        return nil
    }
}

func desktopNavigation(_ text: String, searchEngine: SearchEngine) -> NavigationInput? {
    guard let destination = NavigationInput.resolve(text, searchEngine: searchEngine, applicationForURL: { _ in nil })
    else { return nil }
    switch destination {
    case .page(let url):
        guard isDesktopPage(url) else { return nil }
    case .search:
        let trimmed = text.drop(while: \.isWhitespace)
        if let colon = trimmed.firstIndex(of: ":"),
            !trimmed[..<colon].contains(where: \.isWhitespace)
        {
            return nil
        }
    case .application:
        return nil
    }
    return destination
}

func isDesktopPage(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased() else { return false }
    return (scheme == "http" || scheme == "https") && url.host?.isEmpty == false
        && url.user == nil && url.password == nil
}

func browserURL(_ value: String) throws -> URL {
    guard let url = URL(string: value), NavigationInput.isAllowed(url) else { throw WorkspaceStatus.invalid }
    guard isDesktopPage(url) else { throw WorkspaceStatus.unsupported }
    return url
}

extension Workspace {
    mutating func addDesktopTab(_ url: URL, title: String, in index: Int, isPrivate: Bool) throws -> UUID {
        guard redirectProfile(for: url, originatingProfile: spaces[index].profileID, isPrivate: isPrivate) == nil
        else { throw WorkspaceStatus.unsupported }
        let profile = websiteProfile(for: url, isPrivate: isPrivate)
        let tab = appendNavigationTab(url, profileID: profile, inSpace: index)
        if !title.isEmpty { spaces[index].tabs[spaces[index].tabs.count - 1].title = title }
        _ = selectTab(tab, visitedAt: Date())
        return tab
    }

    mutating func updateDesktopTab(_ tab: UUID, url: URL?, title: String, isPrivate: Bool) throws {
        guard let position = tabLocation(tab) else { throw WorkspaceStatus.invalid }
        let current = spaces[position.space].tabs[position.tab]
        if current.pendingWebNavigation == true {
            guard url == nil || url == current.url else { throw WorkspaceStatus.unsupported }
            if !title.isEmpty { spaces[position.space].tabs[position.tab].title = title }
            return
        }
        if let url, case .replace = navigationAction(tab: tab, to: url, originatingProfile: nil, isPrivate: isPrivate) {
            throw WorkspaceStatus.unsupported
        }
        let snapshot = PageNavigationSnapshot(
            url: url, committedURL: url, title: title, favicon: nil, muted: current.muted ?? false,
            loading: false, failed: false, history: nil)
        _ = updateNavigation(tab: tab, from: snapshot, isPrivate: isPrivate, restoreSession: false)
    }
}

func copyString(_ value: String) -> UnsafeMutablePointer<CChar> {
    let bytes = value.utf8CString
    let output = UnsafeMutablePointer<CChar>.allocate(capacity: bytes.count)
    bytes.withUnsafeBufferPointer {
        if let address = $0.baseAddress { output.initialize(from: address, count: $0.count) }
    }
    return output
}

@c(aven_core_dispose_string)
public func disposeString(_ value: UnsafeMutablePointer<CChar>?) {
    value?.deallocate()
}
