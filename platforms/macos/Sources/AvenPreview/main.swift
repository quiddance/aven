import AppKit
import AvenUI

let app = NSApplication.shared
app.setActivationPolicy(.regular)
if ProcessInfo.processInfo.environment["AVEN_WORKSPACE_PATH"] == nil {
    let state = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("preview-workspace.json")
    setenv("AVEN_WORKSPACE_PATH", state.path, 1)
}

@MainActor
final class PreviewDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { showAvenPreview() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let delegate = MainActor.assumeIsolated { PreviewDelegate() }
app.delegate = delegate
app.run()
