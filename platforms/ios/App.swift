import AvenBrowser
import SwiftUI

@main
struct AvenApp: App {
    var body: some Scene {
        WindowGroup {
            UIKitBrowserScene()
        }
        .commands { MobileBrowserMenu() }
    }
}
