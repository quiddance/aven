import AvenCore
import Foundation

@c(aven_core_page_action_presentation)
public func desktopPageActionPresentation(
    _ committedURL: UnsafePointer<CChar>?, _ security: Int32, _ zoomFactor: Double,
    _ zoomPercent: UnsafeMutablePointer<Int32>?, _ insecure: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    zoomPercent?.pointee = 0
    insecure?.pointee = 0
    guard let zoomPercent, let insecure, zoomPercent != insecure,
        let committedURL, let address = String(validatingCString: committedURL),
        let url = URL(string: address, encodingInvalidCharacters: false), isDesktopPage(url),
        let pageSecurity = PageSecurity(rawValue: Int(security)),
        pageSecurity != .secure || url.scheme?.lowercased() == "https",
        zoomFactor.isFinite, (0.2...6).contains(zoomFactor)
    else { return nil }

    var presentation = PageActionPresentation()
    presentation.pageURL = url
    presentation.security = pageSecurity
    presentation.zoom = zoomFactor
    zoomPercent.pointee = Int32(presentation.zoomPercent)
    insecure.pointee = presentation.insecure ? 1 : 0
    return copyString(presentation.securityTitle)
}
