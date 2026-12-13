#if AVEN_EXAMPLE_MODULES
    import AppKit
    import AvenKit

    extension EngineSmoke {
        func checkModuleSettings() async {
            guard Self.isHeadless else {
                finish(error: "The example requires the hidden browser protocol")
                return
            }
            let settings = SettingsWindowController(
                store: shortcutStore, updates: BrowserUpdates(distribution: false), openGlance: {})
            guard let panel = settings.window, let root = panel.contentView else {
                finish(error: "Missing Settings window")
                return
            }
            panel.appearance = NSAppearance(named: .aqua)
            settings.mountHiddenGeneral()
            guard
                await waitFor({
                    root.layoutSubtreeIfNeeded()
                    return root.hasExampleText("Current appearance: Light")
                }), let toggle = root.exampleButton("Show details"),
                let shortcuts = root.exampleButton("Open Keyboard Shortcuts"),
                toggle.window === panel, shortcuts.window === panel, toggle.state == .off,
                let scroll = toggle.enclosingScrollView
            else {
                finish(error: "General did not mount the two native module controls")
                return
            }
            checks.append("module-settings-mount")
            toggle.scrollToVisible(toggle.bounds)
            let originalHeight = scroll.documentView?.bounds.height ?? 0
            let originalFrame = panel.frame
            toggle.performClick(nil)
            guard
                await waitFor({
                    root.layoutSubtreeIfNeeded()
                    return root.exampleDetail != nil && (scroll.documentView?.bounds.height ?? 0) > originalHeight
                }), panel.frame == originalFrame
            else {
                finish(error: "Details failed to expand inside the existing Settings scroller")
                return
            }
            panel.appearance = NSAppearance(named: .darkAqua)
            guard
                await waitFor({
                    root.layoutSubtreeIfNeeded()
                    return root.hasExampleText("Current appearance: Dark")
                }), toggle.state == .on, toggle === root.exampleButton("Show details")
            else {
                finish(error: "Changing appearance lost the mounted section")
                return
            }
            toggle.performClick(nil)
            guard
                await waitFor({
                    root.layoutSubtreeIfNeeded()
                    return root.exampleDetail == nil && scroll.documentView?.bounds.height == originalHeight
                })
            else {
                finish(error: "Collapsing the section left space behind")
                return
            }
            checks.append("module-settings-resize-theme")
            shortcuts.performClick(nil)
            guard
                await waitFor({
                    root.layoutSubtreeIfNeeded()
                    return settings.showingShortcutFixture && toggle.window == nil && shortcuts.window == nil
                })
            else {
                finish(error: "Shortcut navigation failed to detach General")
                return
            }
            checks.append("module-settings-navigation")
            settings.select(.general)
            guard
                await waitFor({
                    root.layoutSubtreeIfNeeded()
                    return root.exampleButton("Show details")?.state == .off
                }), let fresh = root.exampleButton("Show details"), fresh !== toggle
            else {
                finish(error: "Returning to General did not create fresh state")
                return
            }
            settings.close()
            guard
                await waitFor({
                    root.layoutSubtreeIfNeeded()
                    return fresh.window == nil
                })
            else {
                finish(error: "Closing Settings retained the example")
                return
            }
            checks.append("module-settings-remount-close")
            checks.append("aven-local-headless-modules-v1")
            finish(error: nil)
        }
    }

    extension NSView {
        fileprivate var exampleDescendants: [NSView] {
            subviews.flatMap { [$0] + $0.exampleDescendants }
        }

        fileprivate func exampleButton(_ title: String) -> NSButton? {
            exampleDescendants.compactMap { $0 as? NSButton }.first { $0.title == title }
        }

        fileprivate func hasExampleText(_ title: String) -> Bool {
            exampleDescendants.compactMap { $0 as? NSTextField }.contains { $0.stringValue == title }
        }

        fileprivate var exampleDetail: NSTextField? {
            exampleDescendants.compactMap { $0 as? NSTextField }.first {
                $0.stringValue.hasPrefix("This example follows")
            }
        }
    }
#endif
