import AvenCore
import Foundation

private func desktopPage(
    _ committedURL: UnsafePointer<CChar>?, _ security: Int32, _ zoomFactor: Double, allowInternal: Bool
) -> PageActionPresentation? {
    guard let committedURL, let address = String(validatingCString: committedURL),
        let url = URL(string: address, encodingInvalidCharacters: false),
        let pageSecurity = PageSecurity(rawValue: Int(security)),
        pageSecurity != .secure || url.scheme?.lowercased() == "https",
        zoomFactor.isFinite, (0.2...6).contains(zoomFactor)
    else { return nil }
    let internalPage =
        allowInternal && url.scheme == "chrome" && url.host?.isEmpty == false
        && url.user == nil && url.password == nil && pageSecurity == .unknown
    guard isDesktopPage(url) || internalPage else { return nil }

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
