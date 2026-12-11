import AppKit
import AvenBridge
import AvenKit

extension EngineSmoke {
    func checkGlanceFocus() async {
        guard let coordinator = (window.windowController as? AvenWindowController)?.glances,
            await waitFor({ NSApp.isActive && self.window.isMainWindow })
        else { finish(error: "The native Glance fixture has no active browser window"); return }
        var browserMainEvents = 0
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeMainNotification, object: window, queue: .main
        ) { _ in MainActor.assumeIsolated { browserMainEvents += 1 } }
        defer {
            NotificationCenter.default.removeObserver(observer)
            coordinator.shutdown()
        }
        // Let startup activation settle before putting the fixture in the background.
        try? await Task.sleep(for: .milliseconds(200))
        NSApp.hide(nil)
        guard await waitFor({ NSApp.isHidden && !NSApp.isActive }) else {
            finish(error: "The native Glance fixture could not deactivate"); return
        }
        let frame = window.frame
        let beforeBlank = browserMainEvents
        coordinator.open()
        guard let blank = coordinator.sessions.values.first,
            await waitFor({
                guard let target = blank.page?.nativeView.window else { return false }
                return NSApp.isActive && NSApp.mainWindow === target && NSApp.keyWindow === target
            }), browserMainEvents == beforeBlank, window.frame == frame
        else {
            finish(
                error: "Glance activation failed: active=\(NSApp.isActive), "
                    + "main=\(NSApp.mainWindow?.title ?? "nil"), key=\(NSApp.keyWindow?.title ?? "nil"), "
                    + "page=\(coordinator.sessions.values.first?.page != nil), "
                    + "pageWindow=\(coordinator.sessions.values.first?.page?.nativeView.window?.title ?? "nil"), "
                    + "failure=\(coordinator.sessions.values.first?.error ?? "nil"), "
                    + "frame=\(window.frame == frame), browserMainEvents=\(browserMainEvents - beforeBlank)")
            return
        }
        checks.append("glance-direct-activation")

        window.orderOut(nil)
        shortcutStore.updatePreferences { $0.externalLinksInGlance = true }
        let url = fixture.appendingPathComponent("next")
        let beforeExternal = browserMainEvents
        coordinator.openExternal(url)
        guard
            await waitFor({
                guard let session = coordinator.sessions.values.first(where: { $0.record.url == url }),
                    let page = session.page, let target = page.nativeView.window
                else { return false }
                return !page.loading && page.title.hasPrefix("next-")
                    && NSApp.mainWindow === target && NSApp.keyWindow === target
            }), !window.isVisible, browserMainEvents == beforeExternal,
            let external = coordinator.sessions.values.first(where: { $0.record.url == url }),
            let externalWindow = external.page?.nativeView.window
        else { finish(error: "External Glance routing raised the hidden browser"); return }
        checks.append("glance-external-direct-activation")

        externalWindow.miniaturize(nil)
        guard await waitFor({ externalWindow.isMiniaturized }) else {
            finish(error: "The Glance reuse fixture did not minimize"); return
        }
        NSApp.hide(nil)
        guard await waitFor({ NSApp.isHidden && !NSApp.isActive }) else {
            finish(error: "The Glance reuse fixture could not deactivate"); return
        }
        let beforeReuse = browserMainEvents
        coordinator.openExternal(url)
        guard
            await waitFor({
                NSApp.isActive && NSApp.mainWindow === externalWindow && NSApp.keyWindow === externalWindow
                    && !externalWindow.isMiniaturized
            }), coordinator.sessions.count == 2, coordinator.sessions[external.id] === external,
            !window.isVisible, browserMainEvents == beforeReuse
        else { finish(error: "Reusing Glance activated the browser or replaced its session"); return }
        checks.append("glance-reuse-direct-activation")

        guard NSApp.windowsMenu?.items.contains(where: { $0.title == externalWindow.title }) == true else {
            finish(error: "Glance is missing from the native window list"); return
        }
        NSApp.hide(nil)
        guard await waitFor({ NSApp.isHidden && !NSApp.isActive }) else {
            finish(error: "The Dock reopen fixture could not deactivate"); return
        }
        avenUIReopen()
        guard await waitFor({ NSApp.isActive && NSApp.keyWindow === externalWindow }), !window.isVisible else {
            finish(error: "Dock reopen did not return to Glance"); return
        }
        checks.append("glance-dock-reopen-and-window-list")
        finish(error: nil)
    }
}
