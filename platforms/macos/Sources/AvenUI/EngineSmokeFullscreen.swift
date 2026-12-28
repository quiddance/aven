import AppKit
import AvenBridge
import AvenKit

extension EngineSmoke {
    func checkContentFullscreen() async {
        let store = shortcutStore
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        store.navigate(fixture.appendingPathComponent("fullscreen").absoluteString)
        guard await waitFor({ store.selectedPage?.title == "ready-true" }), let page = store.selectedPage,
            await waitFor({ page.nativeView.window === self.window && self.window.isKeyWindow }),
            let web = page.nativeView.subviews.first
        else {
            finish(
                error: "Fullscreen fixture unavailable: title=\(store.selectedPage?.title ?? "nil"), "
                    + "loading=\(store.selectedPage?.loading ?? false), "
                    + "failure=\(store.selectedPage?.failure ?? "nil"), key=\(window.isKeyWindow), "
                    + "visible=\(window.isVisible)")
            return
        }
        window.ignoresMouseEvents = false
        let originalFrame = window.frame

        func click(_ x: CGFloat, y: CGFloat = 110) async {
            guard let target = web.window else { return }
            let point = web.convert(NSPoint(x: x, y: web.isFlipped ? y : web.bounds.height - y), to: nil)
            for type in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: target.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                {
                    NSApp.postEvent(event, atStart: false)
                    // Allow cross-process hit testing to deliver each event before the next one.
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
        func entered(_ title: String) -> Bool {
            guard let host = web.superview, let target = web.window, let screen = target.screen else { return false }
            let inset = screen.safeAreaInsets
            let safeFrame = NSRect(
                x: screen.frame.minX + inset.left, y: screen.frame.minY + inset.bottom,
                width: screen.frame.width - inset.left - inset.right,
                height: screen.frame.height - inset.top - inset.bottom)
            return page.title == title && host.isInFullScreenMode && target !== window && target.isKeyWindow
                && (target.frame == screen.frame || target.frame == safeFrame) && page.nativeView.window === window
                && window.frame == originalFrame
        }
        func restored() -> Bool {
            web.superview === page.nativeView && web.window === window && window.frame == originalFrame
                && !web.isHiddenOrHasHiddenAncestor
        }
        await click(80)
        guard await waitFor({ entered("fullscreen-surface") }),
            let exit = web.superview?.subviews.compactMap({ $0 as? NSButton }).first,
            exit.title.contains("127.0.0.1"), exit.title.contains("Esc")
        else {
            finish(
                error: "Element fullscreen: title=\(page.title), flipped=\(web.isFlipped), "
                    + "nativeFullscreen=\(web.superview?.isInFullScreenMode ?? false), "
                    + "key=\(web.window?.isKeyWindow ?? false), frame=\(String(describing: web.window?.frame)), "
                    + "screen=\(String(describing: web.window?.screen?.frame)), "
                    + "safeArea=\(String(describing: web.window?.screen?.safeAreaInsets)), "
                    + "owner=\(web.window === window), originalFrame=\(window.frame == originalFrame)")
            return
        }
        // Exercise the website's standard exitFullscreen(), not the native exit button.
        await click(240)
        guard await waitFor({ page.title == "ready-true" && restored() }) else {
            finish(error: "Script exitFullscreen did not restore the original live view"); return
        }
        checks.append("fullscreen-element-and-script-exit")
        await click(80)
        guard await waitFor({ entered("fullscreen-surface") }),
            let nestedExit = web.superview?.subviews.compactMap({ $0 as? NSButton }).first
        else { finish(error: "Could not reenter fullscreen for the nested-frame check"); return }
        let fullscreenWindow = web.window
        await click(80, y: 460)
        guard await waitFor({ entered("fullscreen-nested") && nestedExit.title.contains("localhost") }),
            web.window === fullscreenWindow
        else { finish(error: "Nested fullscreen did not publish its requesting origin"); return }
        await click(240)
        guard await waitFor({ page.title == "ready-true" && restored() }) else {
            finish(error: "The child script exit did not fully restore the original page"); return
        }
        checks.append("fullscreen-nested-frame-origin")
        await click(80)
        guard await waitFor({ entered("fullscreen-surface") }),
            let browserExit = web.superview?.subviews.compactMap({ $0 as? NSButton }).first
        else { finish(error: "Could not enter fullscreen for the browser-owned exit"); return }
        browserExit.performClick(nil)
        guard await waitFor({ page.title == "ready-true" && restored() }) else {
            finish(error: "The browser-owned exit did not restore the original page"); return
        }
        checks.append("fullscreen-browser-exit")
        await click(400)
        guard await waitFor({ entered("fullscreen-player") }), let target = web.window,
            !web.isHiddenOrHasHiddenAncestor, web.visibleRect == web.bounds,
            let videoExit = web.superview?.subviews.compactMap({ $0 as? NSButton }).first,
            videoExit.window === target, !videoExit.visibleRect.isEmpty, videoExit.isEnabled
        else {
            finish(error: "Expected playing fullscreen video with a visible exit control"); return
        }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: target.windowNumber, context: nil, characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)
            {
                target.sendEvent(event)
            }
        }
        guard await waitFor({ page.title == "ready-true" && restored() }) else {
            finish(error: "Escape did not exit video fullscreen and restore its page"); return
        }
        checks.append("fullscreen-video-and-escape")
        await click(400)
        guard await waitFor({ entered("fullscreen-player") }), let presentation = web.window,
            QuitWarning.isEnabled()
        else { finish(error: "Could not prepare the fullscreen quit warning"); return }
        NSApp.terminate(nil)
        guard
            await waitFor({
                restored() && !presentation.isVisible && self.window.attachedSheet?.isVisible == true
                    && self.window.attachedSheet?.isKeyWindow == true
            }), let sheet = window.attachedSheet, sheet.title.hasPrefix("Quit Aven")
        else { finish(error: "Quit warning was not visible over the restored browser"); return }
        window.endSheet(sheet, returnCode: .cancel)
        guard await waitFor({ self.window.isKeyWindow && page.title == "ready-true" && restored() }) else {
            finish(error: "Canceling quit did not return to the video page"); return
        }
        checks.append("fullscreen-quit-cancel")
        await click(80)
        guard await waitFor({ entered("fullscreen-surface") }) else {
            finish(error: "Could not reenter fullscreen for the visibility check"); return
        }
        page.setVisible(false)
        guard web.window === window, web.superview === page.nativeView, web.isHiddenOrHasHiddenAncestor else {
            finish(error: "Hiding a page left its fullscreen content exposed"); return
        }
        page.setVisible(true)
        guard await waitFor({ page.title == "ready-true" && restored() }) else {
            finish(error: "Hidden fullscreen page did not restore"); return
        }
        checks.append("fullscreen-hidden-page-exit")
        await click(80)
        guard await waitFor({ entered("fullscreen-surface") }) else {
            finish(error: "Could not reenter fullscreen for the lock check"); return
        }
        page.accessLocked = true
        guard web.window === window, web.isHiddenOrHasHiddenAncestor else {
            finish(error: "Locking a page left its fullscreen content exposed"); return
        }
        page.accessLocked = false
        page.setVisible(true)
        guard await waitFor({ page.title == "ready-true" && restored() }) else {
            finish(error: "Locked fullscreen page did not restore"); return
        }
        checks.append("fullscreen-lock-exit")
        await click(80)
        guard await waitFor({ entered("fullscreen-surface") }) else {
            finish(error: "Could not reenter fullscreen for the navigation check"); return
        }
        page.load(fixture.appendingPathComponent("next"))
        guard await waitFor({ page.title.hasPrefix("next-") && restored() }) else {
            finish(error: "Navigation left the old page in fullscreen"); return
        }
        checks.append("fullscreen-navigation-exit")
        finish(error: nil)
    }
}
