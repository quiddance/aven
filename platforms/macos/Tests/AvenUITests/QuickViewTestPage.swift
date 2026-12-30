import AppKit
import AvenBridge

@MainActor
final class QuickViewTestPage: NSObject, AVPage {
    func insertMediaText(_ text: String) -> Bool { false }
    var accessLocked = false
    var permissionRequest: AVPermissionRequest? { nil }
    var extensionActions: [[String: Any]] = []
    func performExtensionAction(
        _ identifier: String, completion: @escaping @Sendable (AVExtensionPopup?, String?) -> Void
    ) {
        completion(nil, "No extension fixture")
    }
    let identifier: String
    let nativeView: NSView
    var openingURL: URL?
    var openingModifiers: UInt = 0
    var openingScreenPoint: NSValue?
    var openedFromContextMenu = false
    var openedFromPictureInPicture = false
    var title = "Example"
    var favicon: NSImage?
    var url: URL?
    var siteScriptOrigin: String?
    var committedURLOverride: URL?
    var committedURL: URL? { committedURLOverride ?? url }
    var profileDocument = "fixture"
    var loading = false
    var blockedAds: UInt = 0
    var blockedTrackers: UInt = 0
    var requiresCloseConfirmation = false
    var loadingProgress = 1.0
    var connectionSecurity: AVConnectionSecurity = .unknown
    var hasCertificate = false
    var audioMuted = false
    var audible = false
    var mediaKind: AVMediaKind = .none
    var mediaPlaying = false
    var canTogglePlayback = false
    var canGoToPreviousTrack = false
    var canGoToNextTrack = false
    var pictureInPicture = false
    var capturingCamera = false
    var capturingMicrophone = false
    var meeting = false
    var canFloatMeeting = false
    var zoomFactor = 1.0
    var findMatchCount = 0
    var findActiveMatch = 0
    var actions = [AVPageAction]()
    var findRequests = [(String, Bool, Bool)]()
    var stoppedFind = 0
    var visible = false
    var canGoBack = false
    var canGoForward = false
    var navigationHistory: [String: Any]? { nil }
    var failure: String?
    var loadCount = 0
    var rendererSizes = [NSSize]()
    var onFocus: (() -> Void)?
    var allowsClose = true
    var screenshotImage: NSImage?
    var screenshotRegions = [NSRect]()
    var fullPageRequests = [(Progress, @Sendable (Data?, String?) -> Void)]()
    func captureFullPage(progress: Progress, completion: @escaping @Sendable (Data?, String?) -> Void) {
        fullPageRequests.append((progress, completion))
    }
    init(_ identifier: String, nativeView: NSView? = nil) {
        self.identifier = identifier
        self.nativeView = nativeView ?? NSView()
    }
    func load(_ url: URL) { loadCount += 1; self.url = url }
    func loadWebLink(_ url: URL) { load(url) }
    func loadLinkPreview(_ url: URL) { load(url) }
    var ignoresSiteStyles = false
    func promoteLinkPreview() { audioMuted = false }
    func restoreNavigation(_ urls: [String], selectedIndex: Int) -> Bool { false }
    func extractReaderArticle(_ completion: @escaping ([String: Any]?) -> Void) { completion(nil) }
    var screenshotViewport = NSRect.zero
    func captureScreenshot(in region: NSRect, completion: @escaping @Sendable (NSImage?) -> Void) {
        screenshotRegions.append(region)
        completion(CGRect(x: 0, y: 0, width: 1, height: 1).contains(region) ? screenshotImage : nil)
    }
    func screenshotElement(at point: NSPoint, completion: @escaping @Sendable (NSValue?) -> Void) {
        completion(nil)
    }
    func goBack() {}
    func goForward() {}
    func reload() {}
    func stop() {}
    func perform(_ action: AVPageAction) { actions.append(action) }
    func findText(_ text: String, forward: Bool, next: Bool) { findRequests.append((text, forward, next)) }
    func stopFinding() { stoppedFind += 1; findMatchCount = 0; findActiveMatch = 0 }
    func setVisible(_ visible: Bool) {
        self.visible = visible
        nativeView.isHidden = !visible
    }
    func resize(to size: NSSize) {
        nativeView.setFrameSize(size)
        rendererSizes.append(size)
    }
    func focus() { onFocus?() }
    func requestClose(_ completion: @escaping @Sendable (Bool) -> Void) { completion(allowsClose) }
}
