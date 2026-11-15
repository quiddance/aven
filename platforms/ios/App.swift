import AvenBrowser
import SwiftUI

@main
struct AvenApp: App {
    @StateObject private var workspace = WebKitWorkspace()

    var body: some Scene {
        WindowGroup {
            UIKitBrowserScene(workspace: workspace)
        }
        .commands { MobileBrowserMenu() }
    }
}
