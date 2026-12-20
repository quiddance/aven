import AvenBridge
import AvenKit
import SwiftUI

extension EngineSmoke {
    func checkHeadlessPlayback() async -> Bool {
        guard let root = window.contentView else {
            finish(error: "Missing media fixture host")
            return false
        }
        let created = await withCheckedContinuation { continuation in
            engine.createPage(UUID().uuidString, profile: shortcutStore.space.profileID.uuidString) { page, _ in
                continuation.resume(returning: page)
            }
        }
        guard let page = created else {
            finish(error: "Cannot create media fixture page")
            return false
        }
        let host = NSHostingView(rootView: PageHost(page: page))
        host.frame = root.bounds
        root.addSubview(host)
        defer {
            host.removeFromSuperview()
            engine.closePage(page.identifier)
        }
        page.setVisible(true)
        page.load(fixture.appendingPathComponent("protected-media"))
        let ready = "protected-media-ready"
        let completed = await waitFor(
            { page.title == ready || page.title.hasPrefix("protected-media-error:") }, iterations: 200)
        guard completed, page.title == ready else {
            finish(error: "Clear Key H.264/AAC playback failed or timed out. \(page.title)")
            return false
        }
        checks += ["encrypted-media-playback", "h264-aac-codecs", "widevine-license-gate"]
        return true
    }
}
