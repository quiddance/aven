import AvenBridge
import AvenKit
import SwiftUI

extension EngineSmoke {
    static let mediaChecks = [
        "encrypted-media-playback", "h264-aac-codecs", "widevine-license-gate",
        "progressive-mp4-adts", "web-audio-aac", "webrtc-h264-vp8-opus",
    ]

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
            { page.title == ready || page.title.hasPrefix("protected-media-error:") }, iterations: 500)
        guard completed, page.title == ready else {
            finish(error: "Media playback or WebRTC failed or timed out. \(page.title)")
            return false
        }
        checks += Self.mediaChecks
        return true
    }
}
