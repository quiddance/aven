import AppKit
import AvenBridge
import AvenKit
import QuartzCore
import SwiftUI

private final class PageVisibilityProbe: NSView {
    var didHide: (() -> Void)?
    override func viewDidHide() {
        super.viewDidHide()
        didHide?()
    }
}

extension EngineSmoke {
    func checkWarmTabSwitching() async {
        let store = shortcutStore
        var pages = [AVPage]()
        for path in ["first", "next"] {
            store.navigate(fixture.appendingPathComponent(path).absoluteString)
            guard
                await waitFor({
                    store.selectedPage?.title.hasPrefix(path + "-") == true
                        && store.selectedPage?.nativeView.window === self.window
                        && store.selectedPage?.nativeView.isHiddenOrHasHiddenAncestor == false
                        && store.selectedPage?.hasDisplayFrame == true
                }), let page = store.selectedPage
            else { finish(error: "Could not warm the tab-switch fixture"); return }
            pages.append(page)
        }
        guard let container = pages[0].nativeView.superview,
            pages[1].nativeView.superview === container
        else { finish(error: "Warm Chromium views did not retain their host"); return }
        guard await waitFor({ self.pagePresentationIsOpaque(pages[1]) }) else {
            finish(error: "The fixture window did not reach a stable presentation"); return
        }
        for index in 0..<30 {
            let page = pages[index % 2]
            guard let id = UUID(uuidString: page.identifier) else {
                finish(error: "Invalid fixture tab identity"); return
            }
            guard let cachedFrame = cachedFrameID(page) else {
                finish(error: "The warm tab had no pre-existing compositor surface"); return
            }
            withAnimation(.easeInOut(duration: 0.4)) { store.selectTab(id) }
            guard cachedFrameID(page) == cachedFrame, page.hasDisplayFrame == true, store.selectedPage === page,
                page.failure == nil,
                page.nativeView.window === window, page.nativeView.superview === container,
                !page.nativeView.isHiddenOrHasHiddenAncestor,
                page.nativeView.alphaValue == 1, container.alphaValue == 1,
                page.nativeView.layer?.animationKeys()?.isEmpty ?? true,
                container.layer?.animationKeys()?.isEmpty ?? true
            else { finish(error: "Warm tab selection deferred or animated its native view"); return }
            try? await Task.sleep(for: .milliseconds(20))
            guard pagePresentationIsOpaque(page) else {
                finish(error: "The live page or an ancestor faded after tab selection"); return
            }
        }
        checks += ["tab-switch-native-handoff", "tab-switch-no-transition"]
        guard await checkSpaceSwipeHandoff() else { return }
        checks += ["space-switch-native-handoff", "space-swipe-page-before-settling"]
        guard await checkDrawerBackAndSwipeParity() else { return }
        checks.append("drawer-back-swipe-transition")
        finish(error: nil)
    }

    func cachedFrameID(_ page: AVPage) -> String? {
        page.cachedDisplayFrameID ?? nil
    }

    private func pagePresentationIsOpaque(_ page: AVPage) -> Bool {
        var view: NSView? = page.nativeView
        while let current = view {
            guard !current.isHidden, current.alphaValue == 1 else { return false }
            view = current.superview
        }
        var layer = page.nativeView.layer ?? page.nativeView.superview?.layer
        while let current = layer {
            guard abs(current.opacity - 1) < 0.001,
                abs((current.presentation()?.opacity ?? current.opacity) - 1) < 0.001
            else { return false }
            for key in current.animationKeys() ?? [] {
                let animation = current.animation(forKey: key)
                if (animation as? CABasicAnimation)?.keyPath == "opacity" || animation is CATransition { return false }
            }
            layer = current.superlayer
        }
        return true
    }

    private func checkSpaceSwipeHandoff() async -> Bool {
        let store = shortcutStore, profile = store.space.profileID
        var ids = [UUID](), pages = [AVPage]()
        for path in ["first", "next"] {
            store.addSpace(name: "Swipe \(path)", profileID: profile)
            store.navigate(fixture.appendingPathComponent(path).absoluteString)
            guard
                await waitFor({
                    store.selectedPage?.title.hasPrefix(path + "-") == true
                        && store.selectedPage?.nativeView.window === self.window
                        && store.selectedPage?.nativeView.isHiddenOrHasHiddenAncestor == false
                        && store.selectedPage?.hasDisplayFrame == true
                }),
                let page = store.selectedPage
            else { finish(error: "Could not load the Space swipe fixture"); return false }
            ids.append(store.space.id)
            pages.append(page)
        }
        guard let container = pages[0].nativeView.superview,
            pages.allSatisfy({ $0.nativeView.superview === container && $0.nativeView.window === window })
        else { finish(error: "Visited Space pages did not retain their native host"); return false }
        var visibilityGap = false, hideObservations = 0
        let probes = pages.map { page in
            let probe = PageVisibilityProbe()
            probe.didHide = {
                hideObservations += 1
                if pages.allSatisfy({ $0.nativeView.isHiddenOrHasHiddenAncestor }) { visibilityGap = true }
            }
            page.nativeView.addSubview(probe)
            return probe
        }
        defer { for probe in probes { probe.didHide = nil; probe.removeFromSuperview() } }
        for index in 0..<30 {
            let selected = index % 2, page = pages[selected]
            guard let cachedFrame = cachedFrameID(page) else {
                finish(error: "The warm Space had no pre-existing compositor surface"); return false
            }
            withAnimation(.easeInOut(duration: 0.4)) { store.selectSpace(ids[selected]) }
            guard cachedFrameID(page) == cachedFrame, page.hasDisplayFrame == true, !visibilityGap,
                store.selectedPage === page,
                page.nativeView.window === window,
                page.nativeView.superview === container, pagePresentationIsOpaque(page)
            else { finish(error: "Warm Space selection deferred or animated its native handoff"); return false }
            try? await Task.sleep(for: .milliseconds(20))
            guard pages.allSatisfy({ $0.nativeView.superview === container && $0.nativeView.window === window }),
                pages[(selected + 1) % 2].nativeView.isHidden, pagePresentationIsOpaque(page)
            else { finish(error: "A Space switch detached its warm view during sidebar presentation"); return false }
        }
        guard hideObservations >= 30, !visibilityGap else {
            finish(error: "Space visibility observation missed a hide or found a blank handoff"); return false
        }
        guard let session = sidebarSwipeRegion()?.session else {
            finish(error: "The actual sidebar swipe region is missing"); return false
        }
        store.selectSpace(ids[0])
        guard await waitFor({ !session.selectionAnimating && pages[0].nativeView.window === self.window }),
            let swipe = session.begin(selection: ids[0], spaces: store.workspace.spaces.map(\.id))
        else { finish(error: "Could not begin the Space swipe fixture"); return false }
        guard session.update(swipe.id, amount: -0.35, phase: .ended, finished: false, store: store),
            store.space.id == ids[1], store.selectedPage === pages[1],
            await waitFor({
                pages[1].nativeView.window === self.window && !pages[1].nativeView.isHiddenOrHasHiddenAncestor
            }), session.swipe?.finished == false, pagePresentationIsOpaque(pages[1])
        else { finish(error: "The Space page waited for sidebar settling or faded on selection"); return false }
        guard session.update(swipe.id, amount: -0.7, finished: false, store: store),
            session.update(swipe.id, amount: -1, finished: true, store: store),
            await waitFor({ session.swipe == nil }), store.selectedPage === pages[1]
        else { finish(error: "Space swipe settling changed its already-selected page"); return false }
        let detached = pages[0]
        guard let beforeResize = cachedFrameID(detached) else {
            finish(error: "The inactive page had no surface before resizing"); return false
        }
        let oldSize = detached.nativeView.bounds.size
        detached.resize(to: NSSize(width: oldSize.width - 1, height: oldSize.height))
        guard cachedFrameID(detached) == nil else {
            finish(error: "A hidden resize retained a surface of the wrong size"); return false
        }
        store.selectSpace(ids[0])
        guard await waitFor({ detached.hasDisplayFrame == true }), cachedFrameID(detached) != beforeResize else {
            finish(error: "The resized page did not prepare a replacement surface"); return false
        }
        store.selectSpace(ids[1])
        detached.load(fixture.appendingPathComponent("next"))
        guard await waitFor({ detached.title.hasPrefix("next-") && !detached.loading }),
            cachedFrameID(detached) == nil
        else { finish(error: "Hidden navigation retained the previous document surface"); return false }
        store.selectSpace(ids[0])
        guard await waitFor({ detached.hasDisplayFrame == true }) else {
            finish(error: "The background navigation did not prepare its new surface"); return false
        }
        store.selectSpace(ids[1])
        guard let oldFrame = cachedFrameID(detached) else {
            finish(error: "The inactive page lost its warm surface prematurely"); return false
        }
        detached.nativeView.removeFromSuperview()
        guard cachedFrameID(detached) == nil else {
            finish(error: "A detached page retained its display cache"); return false
        }
        // The fixture owns this manual removal, so restore it before SwiftUI reconciles selection.
        container.addSubview(detached.nativeView)
        store.selectSpace(ids[0])
        guard await waitFor({ detached.hasDisplayFrame == true && detached.nativeView.window === self.window }),
            cachedFrameID(detached) != oldFrame
        else {
            finish(
                error: "Detached attachment check: mounted=\(detached.nativeView.window === window) "
                    + "display=\(detached.hasDisplayFrame == true) old=\(oldFrame) "
                    + "current=\(cachedFrameID(detached) ?? "nil")")
            return false
        }
        store.selectSpace(ids[1])
        return true
    }

    private func sidebarSwipeRegion() -> SidebarSwipeRegion.SwipeView? {
        var pending = window.contentView.map { [$0] } ?? []
        while let view = pending.popLast() {
            if let region = view as? SidebarSwipeRegion.SwipeView { return region }
            pending.append(contentsOf: view.subviews)
        }
        return nil
    }

    private func checkDrawerBackAndSwipeParity() async -> Bool {
        let store = shortcutStore
        guard let page = store.selectedPage, let container = page.nativeView.superview else {
            finish(error: "Missing live drawer source page"); return false
        }
        let space = store.space.id, tab = store.selectedTab?.id, url = page.url, title = page.title
        let regularWidth = page.screenshotViewport.width
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for section in [LibrarySection.media, .downloads] {
            for swipe in [false, true] {
                store.librarySection = section
                try? await Task.sleep(for: .milliseconds(350))
                let drawerWidth = page.screenshotViewport.width
                guard drawerWidth < regularWidth - 1, let region = sidebarSwipeRegion(),
                    let session = region.session
                else { finish(error: "The drawer fixture did not change its viewport width"); return false }
                if swipe {
                    guard
                        let gesture = session.begin(
                            selection: space, spaces: store.presentationWorkspace.spaces.map(\.id),
                            librarySection: section),
                        session.update(gesture.id, amount: -0.5, finished: false, store: store),
                        store.librarySection == section,
                        session.update(
                            gesture.id, amount: -0.15, phase: .ended, finished: false, store: store,
                            reduceMotion: region.reduceMotion),
                        session.swipe == nil, store.librarySection == nil,
                        !session.update(gesture.id, amount: -1, finished: true, store: store)
                    else { finish(error: "The drawer swipe did not retire before Back dismissal"); return false }
                } else {
                    LibraryView.dismiss(store, reduceMotion: reduced)
                }
                var widths = [CGFloat]()
                for _ in 0..<25 {
                    try? await Task.sleep(for: .milliseconds(16))
                    widths.append(page.screenshotViewport.width)
                    guard store.space.id == space, store.selectedTab?.id == tab, store.selectedPage === page,
                        page.url == url, page.title == title, !page.loading,
                        page.nativeView.window === window, page.nativeView.superview === container
                    else { finish(error: "Drawer dismissal replaced or moved the live page"); return false }
                }
                guard abs(page.screenshotViewport.width - regularWidth) < 1, pagePresentationIsOpaque(page),
                    reduced || widths.contains(where: { $0 > drawerWidth + 0.5 && $0 < regularWidth - 0.5 })
                else {
                    finish(error: "Drawer \(section) swipe=\(swipe) snapped its width or failed to finish: \(widths)")
                    return false
                }
            }
        }
        return true
    }
}
