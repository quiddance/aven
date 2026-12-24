import AppKit
import AvenBridge
import AvenKit

extension EngineSmoke {
    func checkTabOpenerNavigation() async -> Bool {
        let store = shortcutStore
        store.navigate(fixture.appendingPathComponent("tab-opener-source").absoluteString)
        guard await waitFor({ store.selectedPage?.title == "opener-source" && store.selectedPage?.loading == false }),
            let parent = store.selectedTab?.id, let source = store.selectedPage
        else { finish(error: "Opener fixture did not load"); return false }

        func click(_ page: AVPage, y: CGFloat, modifiers: NSEvent.ModifierFlags = []) async -> Bool {
            guard !Self.isHeadless || (!window.isVisible && !NSApp.isActive),
                page.nativeView.window === window, let root = window.contentView
            else { return false }
            root.layoutSubtreeIfNeeded()
            let view = page.nativeView
            let point = view.convert(NSPoint(x: 80, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
            let hit = root.superview?.convert(point, from: nil) ?? point
            guard let target = root.hitTest(hit), target === view || target.isDescendant(of: view) else { return false }
            // Deliver only to this disposable page; never post desktop input or activate its window.
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: modifiers,
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                else { return false }
                if type == .leftMouseDown { target.mouseDown(with: event) } else { target.mouseUp(with: event) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return !Self.isHeadless || (!window.isVisible && !NSApp.isActive)
        }

        // Leave an unrelated following row so appending at the end cannot pass as adjacent placement.
        store.navigate(fixture.appendingPathComponent("tab-opener-next").absoluteString)
        guard let following = store.selectedTab?.id, following != parent else {
            finish(error: "Could not create the neighboring tab"); return false
        }
        store.selectTab(parent)
        guard await waitFor({ store.selectedPage === source && source.nativeView.window === self.window }) else {
            finish(error: "Could not return to the link source"); return false
        }
        for background in [false, true] {
            let before = Set(store.space.tabs.map(\.id))
            guard await click(source, y: background ? 90 : 30, modifiers: background ? .command : []),
                await waitFor({ store.space.tabs.contains { !before.contains($0.id) } }),
                let child = store.space.tabs.first(where: { !before.contains($0.id) }),
                let page = store.pages[child.id],
                await waitFor({ page.title == "opener-child" && !page.loading })
            else { finish(error: "Link did not create an opener-owned tab (background=\(background))"); return false }
            let rows = store.space.sidebarTabRows.map(\.id)
            guard let index = rows.firstIndex(of: parent),
                rows[index...].prefix(3).elementsEqual([parent, child.id, following]),
                let connection = child.connectionID, store.tab(parent)?.connectionID == connection
            else { finish(error: "Link did not open next to its source"); return false }
            guard store.selectedTab?.id == (background ? parent : child.id) else {
                finish(error: "Opener navigation changed link foreground/background behavior"); return false
            }
            if background {
                guard let toast = store.toast, toast.tabID == child.id else {
                    finish(error: "Background-tab toast lost its opened tab"); return false
                }
                store.activateToast(toast.id)
                guard store.selectedTab?.id == child.id, store.selectedPage === page, store.toast == nil else {
                    finish(error: "Background-tab toast did not select its existing page"); return false
                }
                checks.append("tab-opener-background-toast")
            }
            guard !page.canGoBack, store.canGoBack else {
                finish(error: "Child tab did not expose opener Back (background=\(background))"); return false
            }
            guard await waitFor({ page.nativeView.window === self.window && page.nativeView.bounds.height > 0 }),
                await click(page, y: 30),
                await waitFor({ page.title == "opener-next" && !page.loading && page.canGoBack })
            else {
                finish(error: "Child tab did not navigate within its history (background=\(background))"); return false
            }
            store.performCommand(.back)
            guard await waitFor({ page.title == "opener-child" && !page.loading && !page.canGoBack }),
                store.selectedTab?.id == child.id, store.canGoBack
            else { finish(error: "Back did not consume the child tab's history first"); return false }
            store.performCommand(.back)
            guard await waitFor({ store.tab(child.id) == nil && store.selectedTab?.id == parent }),
                store.selectedPage === source, source.title == "opener-source", !store.canGoBack
            else {
                finish(error: "Back at the first history entry did not close and return to the opener"); return false
            }
            checks.append(background ? "tab-opener-command-click" : "tab-opener-target-blank")
        }
        return true
    }
}
