import AvenCore
import Foundation

@c(aven_core_media_dismissal)
public func desktopMediaDismissal(_ state: Int32, _ available: Int32, _ playing: Int32, _ dismiss: Int32) -> Int32 {
    guard let current = MediaDismissal(rawValue: state) else { return MediaDismissal.visible.rawValue }
    return current.updated(available: available != 0, playing: playing != 0, dismiss: dismiss != 0).rawValue
}

private func desktopPage(
    _ committedURL: UnsafePointer<CChar>?, _ security: Int32, _ zoomFactor: Double, allowInternal: Bool
) -> PageActionPresentation? {
    guard let committedURL, let address = String(validatingCString: committedURL),
        let url = URL(string: address, encodingInvalidCharacters: false),
        let pageSecurity = PageSecurity(rawValue: Int(security))
    else { return nil }
    return desktopPage(url, pageSecurity, zoomFactor, allowInternal: allowInternal)
}

func desktopPage(
    _ url: URL, _ pageSecurity: PageSecurity, _ zoomFactor: Double, allowInternal: Bool,
    validLocalPath: (URL) -> Bool = { $0.path.hasPrefix("/") }
) -> PageActionPresentation? {
    guard pageSecurity != .secure || url.scheme?.lowercased() == "https",
        zoomFactor.isFinite, (0.2...6).contains(zoomFactor)
    else { return nil }
    let internalPage =
        allowInternal && url.scheme == "chrome" && url.host?.isEmpty == false
        && url.user == nil && url.password == nil && pageSecurity == .unknown
    let localFile =
        allowInternal && url.isFileURL && (url.host ?? "").isEmpty && validLocalPath(url)
        && url.user == nil && url.password == nil && pageSecurity == .unknown
    guard isDesktopPage(url) || internalPage || localFile else { return nil }

    var presentation = PageActionPresentation()
    presentation.pageURL = url
    presentation.security = pageSecurity
    presentation.zoom = zoomFactor
    return presentation
}

@c(aven_core_page_action_presentation)
public func desktopPageActionPresentation(
    _ committedURL: UnsafePointer<CChar>?, _ security: Int32, _ zoomFactor: Double,
    _ zoomPercent: UnsafeMutablePointer<Int32>?, _ insecure: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    zoomPercent?.pointee = 0
    insecure?.pointee = 0
    guard let zoomPercent, let insecure, zoomPercent != insecure,
        let presentation = desktopPage(committedURL, security, zoomFactor, allowInternal: false)
    else { return nil }
    zoomPercent.pointee = Int32(presentation.zoomPercent)
    insecure.pointee = presentation.insecure ? 1 : 0
    return copyString(presentation.securityTitle)
}

public typealias DesktopPageActionVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, Int32, Int32
    ) -> Void

@c(aven_core_visit_page_action_presentation)
public func visitDesktopPageActionPresentation(
    _ committedURL: UnsafePointer<CChar>?, _ security: Int32, _ zoomFactor: Double, _ certificate: Int32,
    _ context: UnsafeMutableRawPointer?, _ visit: DesktopPageActionVisitor?
) {
    guard let visit, certificate == 0 || certificate == 1,
        var page = desktopPage(committedURL, security, zoomFactor, allowInternal: true)
    else { return }
    page.hasCertificate = certificate == 1
    let connection = page.connection
    visit(
        context, connection.title, connection.detail, connection.symbol, Int32(page.zoomPercent),
        page.insecure ? 1 : 0, connection.canInspect ? 1 : 0)
}

public typealias DesktopPageSiteVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, Int32,
        UnsafePointer<CChar>, Int32, Int32, Int32, Int32
    ) -> Void

// Resolve site controls against a single preferences snapshot. Never expose
// regular site overrides or settings destinations to an off-the-record panel.
@c(aven_core_workspace_visit_page_site_controls)
public func visitDesktopPageSiteControls(
    _ handle: UnsafeMutableRawPointer?, _ committedURL: UnsafePointer<CChar>?, _ isPrivate: Int32,
    _ context: UnsafeMutableRawPointer?, _ visit: DesktopPageSiteVisitor?
) {
    guard let handle, let visit, isPrivate == 0,
        var page = desktopPage(committedURL, 0, 1, allowInternal: false)
    else { return }
    page.tabURL = page.pageURL
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    owner.visitSnapshot { workspace in
        let preferences = workspace.preferences ?? BrowserPreferences()
        let style = page.transparencyHost ?? ""
        let rule = preferences.siteTransparencyRule(for: style)
        let blocking = preferences.contentBlocking
        let host = page.blockingHost ?? ""
        let exception = blocking.exception(for: host)
        visit(
            context, page.siteSettingsAddress ?? "", style, preferences.transparentWebContent ? 1 : 0,
            (rule?.enabled ?? true) ? 1 : 0, host, blocking.blockAds ? 1 : 0, blocking.blockTrackers ? 1 : 0,
            exception.allowAds ? 1 : 0, exception.allowTrackers ? 1 : 0)
    }
}

@c(aven_core_display_address)
public func desktopDisplayAddress(
    _ visibleURL: UnsafePointer<CChar>?, _ showFullURL: Int32
) -> UnsafeMutablePointer<CChar>? {
    guard let visibleURL, let address = String(validatingCString: visibleURL),
        let url = URL(string: address, encodingInvalidCharacters: false), url.scheme != nil,
        url.user == nil, url.password == nil
    else { return nil }
    var page = PageActionPresentation()
    page.tabURL = url
    return page.displayAddress(showFullURL: showFullURL == 1).flatMap(copyString)
}
