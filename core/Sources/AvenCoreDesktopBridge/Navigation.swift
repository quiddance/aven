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

// This is a distinct browser command. Typed addresses, web navigation,
// sharing, pasted links and external dispatch remain web-only.
func desktopPickedFile(_ value: String) throws -> URL {
    guard value.hasPrefix("file:///"), !value.contains("\\"),
        let url = URL(string: value, encodingInvalidCharacters: false),
        url.isFileURL, url.host?.isEmpty != false, url.query == nil, url.fragment == nil,
        let path = String(value.dropFirst(8)).removingPercentEncoding,
        let drive = path.first, drive.isASCII, drive.isLetter, path.dropFirst().hasPrefix(":/"),
        !path.dropFirst(2).contains(":"), !path.contains("\0"), !path.contains("\\"),
        !path.hasSuffix("/"), !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    else { throw WorkspaceStatus.unsupported }
    return url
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

    mutating func updateDesktopTab(
        _ tab: UUID, url: URL?, title: String, isPrivate: Bool, favicon: Data? = nil
    ) throws {
        guard let position = tabLocation(tab) else { throw WorkspaceStatus.invalid }
        let current = spaces[position.space].tabs[position.tab]
        guard current.folioID == nil else { throw WorkspaceStatus.unsupported }
        if current.pendingWebNavigation == true {
            guard url == nil || url == current.url else { throw WorkspaceStatus.unsupported }
            if !title.isEmpty { spaces[position.space].tabs[position.tab].title = title }
            return
        }
        if let url, case .replace = navigationAction(tab: tab, to: url, originatingProfile: nil, isPrivate: isPrivate) {
            throw WorkspaceStatus.unsupported
        }
        let snapshot = PageNavigationSnapshot(
            url: url, committedURL: url, title: title, favicon: favicon, muted: current.muted ?? false,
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

// Existing AvenTab storage is shared with macOS (whose image bytes can be TIFF).
let desktopFaviconByteLimit = 1_048_576

extension AvenTab {
    var desktopStoredFavicon: Data? {
        guard let faviconData, !faviconData.isEmpty, faviconData.count <= desktopFaviconByteLimit else { return nil }
        return faviconData
    }
}

public typealias DesktopFaviconVisitor =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<UInt8>?, Int32) -> Void

@c(aven_core_workspace_visit_tab_favicon_in_window)
public func visitDesktopTabFavicon(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ tab: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopFaviconVisitor?
) -> Int32 {
    guard let handle, let tab, let key = String(validatingCString: tab), let visitor else {
        return WorkspaceStatus.invalid.rawValue
    }
    // Archive row IDs and open tab IDs belong to separate namespaces.
    let archive = key.hasPrefix("archive:")
    guard let id = UUID(uuidString: archive ? String(key.dropFirst("archive:".count)) : key) else {
        return WorkspaceStatus.invalid.rawValue
    }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = child.flatMap(owner.regularWindow(for:))
    guard child == nil || window != nil else { return WorkspaceStatus.invalid.rawValue }
    var status = WorkspaceStatus.invalid
    func publish(_ source: AvenTab) {
        // Unusable saved image bytes must not hide a valid custom text icon.
        let data = source.desktopStoredFavicon ?? Data()
        (source.icon ?? "").withCString { icon in
            data.withUnsafeBytes { bytes in
                visitor(context, icon, bytes.bindMemory(to: UInt8.self).baseAddress, Int32(data.count))
            }
        }
        status = .ok
    }
    if archive {
        owner.visitArchiveIcon(id, in: window?.id, publish)
    } else {
        owner.visitSnapshot(in: window?.id) { workspace in
            guard let position = workspace.tabLocation(id), let profile = workspace.profile(forTab: id),
                workspace.profiles.contains(where: { $0.id == profile })
            else { return }
            publish(workspace.spaces[position.space].tabs[position.tab])
        }
    }
    return status.rawValue
}

@c(aven_core_workspace_update_navigation_favicon)
public func updateDesktopNavigationFavicon(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ tab: UnsafePointer<CChar>?,
    _ expectedURL: UnsafePointer<CChar>?, _ address: UnsafePointer<CChar>?, _ title: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ bytes: UnsafePointer<UInt8>?, _ count: Int32,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    var status = WorkspaceStatus.invalid.rawValue
    do {
        guard let handle, let tab, let id = String(validatingCString: tab).flatMap(UUID.init(uuidString:)),
            let expectedURL, let expected = String(validatingCString: expectedURL),
            let address, let address = String(validatingCString: address),
            let title, let title = String(validatingCString: title),
            let profile, let profile = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
            let bytes, count > 0, Int(count) <= desktopFaviconByteLimit
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let window = child.flatMap(owner.regularWindow(for:))
        guard child == nil || window != nil else { throw WorkspaceStatus.invalid }
        try owner.updateNavigationFavicon(
            in: window?.id, tab: id, expectedURL: expected, address: address, title: title, profile: profile,
            favicon: Data(bytes: bytes, count: Int(count)))
        outcome(.ok, status: &status, error: error)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: &status, error: error)
    }
    return status
}
