import AvenBridge
import AvenCore
import Foundation

@MainActor
struct ChromiumDriver: BrowserDriver {
    let bridge: AVEngine
    let engine: BrowserEngine = .chromium

    init(_ bridge: AVEngine) { self.bridge = bridge }

    func createPage(_ id: UUID, profile: UUID, completion: @escaping (AVPage?, String?) -> Void) {
        guard bridge.bridgeVersion == AVBridgeVersion else {
            completion(nil, "The browser framework and Chromium engine versions do not match.")
            return
        }
        bridge.createPage(id.uuidString, profile: profile.uuidString, completion: completion)
    }

    func closePage(_ id: UUID) {
        bridge.closePage(id.uuidString)
    }
}
