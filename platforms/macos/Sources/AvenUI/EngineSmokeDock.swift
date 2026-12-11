import AppKit

extension EngineSmoke {
    func checkDockWindows() async {
        guard let delegate = NSApp.delegate,
            delegate.responds(to: #selector(NSApplicationDelegate.applicationDockMenu(_:))),
            delegate.applicationDockMenu?(NSApp) == nil
        else { finish(error: "The engine still supplies a custom Dock profile menu"); return }
        checks.append("dock-native-window-menu")
        guard !window.isExcludedFromWindowsMenu, let menu = NSApp.windowsMenu else {
            finish(error: "The browser is excluded from the native window list"); return
        }
        menu.update()
        guard menu.items.contains(where: { $0.title == window.title }) else {
            finish(error: "The native window list omits Aven: \(menu.items.map(\.title))"); return
        }
        checks.append("dock-browser-window-listed")
        guard let owner = window.windowController as? AvenWindowController else {
            finish(error: "The Dock fixture lost its browser owner"); return
        }
        owner.openRegularWindow()
        guard
            let child = NSApp.windows.first(where: {
                $0 !== window && $0.windowController is AvenWindowController && $0.isVisible
            }),
            let controller = child.windowController as? AvenWindowController
        else {
            finish(error: "The second browser window did not open"); return
        }
        child.title = "Aven — Dock Fixture"
        controller.showFrontWindow()
        menu.update()
        guard menu.items.contains(where: { $0.title == child.title }),
            menu.items.contains(where: { $0.title == window.title })
        else {
            finish(error: "The native window menu did not retain both browsers: \(menu.items.map(\.title))"); return
        }
        window.makeKeyAndOrderFront(nil)
        guard await waitFor({ window.isKeyWindow }) else {
            finish(error: "The first browser could not become key before menu selection"); return
        }
        menu.update()
        guard let index = menu.items.firstIndex(where: { $0.title == child.title }) else {
            finish(error: "The second browser disappeared from the window list"); return
        }
        menu.performActionForItem(at: index)
        guard await waitFor({ child.isKeyWindow }) else {
            finish(error: "The native window action did not select its browser"); return
        }
        checks.append("dock-window-selected")
        child.performClose(nil)
        guard await waitFor({ !child.isVisible && !child.isMiniaturized }) else {
            finish(error: "The disposable second browser did not close"); return
        }
        menu.update()
        guard !menu.items.contains(where: { $0.title == child.title }) else {
            finish(error: "The native window menu retained a closed browser"); return
        }
        checks.append("dock-closed-window-removed")
        finish(error: nil)
    }
}
