import AppKit
import AvenCore
import EidosHost

// Isolated guest only. Synthetic, windowless consumer of the actual Settings transfer.
typealias Navigation = DesktopSettingsNavigation

func mount(_ transfer: DesktopSettingsTransfer) -> EidosHost {
    let app = Data(transfer.window.uuidString.utf8).withUnsafeBytes { window in
        Data(transfer.session.uuidString.utf8).withUnsafeBytes { session in
            aven_settings_probe_create(
                EidosBytes(data: window.bindMemory(to: UInt8.self).baseAddress, len: window.count),
                EidosBytes(data: session.bindMemory(to: UInt8.self).baseAddress, len: session.count))
        }
    }
    guard let app else { fatalError("Settings factory rejected valid identifiers") }
    let host = EidosHost(application: app, registry: EidosNativeRegistry())
    host.lifecycle(0)
    host.resize(CGSize(width: 320, height: 740))
    return host
}

func controls(_ view: NSView) -> [NSButton] {
    let children = view.subviews.flatMap(controls)
    guard let button = view as? NSButton else { return children }
    return [button] + children
}

func row(_ host: EidosHost, _ title: String) -> NSButton {
    let found = controls(host.root).filter { $0.accessibilityLabel() == title }
    guard found.count == 1, let result = found.first else { fatalError("Missing or duplicated Settings row") }
    return result
}

func update(_ transfer: DesktopSettingsTransfer, _ current: Navigation.Host, admitted: Bool = true) -> Data {
    guard let body = transfer.refresh(current: current, admitted: admitted) else { fatalError("Settings read failed") }
    return withUnsafeBytes(of: transfer.revision.littleEndian) { Data($0) } + body
}

func settle() {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
}

_ = NSApplication.shared
let included = Navigation.Host.macOS(
    account: .unavailable, accountTitle: "Synthetic Account", profileAccessible: true, browserSource: true)
let excluded = Navigation.Host.macOS(
    account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
let windows = Navigation.Host.windows(siteTransparency: true)
let nav = Navigation(window: UUID(), host: included)
let other = Navigation(window: UUID(), host: windows)
let primary = DesktopSettingsTransfer(nav)
let sibling = DesktopSettingsTransfer(other)
let a = mount(primary)
let b = mount(sibling)
var first: [Data] = []
var second: [Data] = []
a.onIntent = { first.append($0) }
b.onIntent = { second.append($0) }
precondition(controls(a.root).isEmpty && controls(b.root).isEmpty)
let initial = update(primary, included)
precondition(a.updateSnapshot(initial))
precondition(b.updateSnapshot(update(sibling, windows)))
let general = row(a, "General")
let peer = row(b, "General")
precondition(general !== peer && general.isAccessibilitySelected() && peer.isAccessibilitySelected())
precondition(row(a, "Dock Icon").isEnabled && row(b, "App Icon").isEnabled)
row(a, "Synthetic Account").performClick(nil)
settle()
precondition(first.count == 1 && second.isEmpty)
precondition(primary.perform(first.removeFirst(), current: included, admitted: true))
precondition(nav.snapshot.selected == .account)
precondition(a.updateSnapshot(update(primary, included)))
precondition(row(a, "Synthetic Account").isAccessibilitySelected())
precondition(!general.isAccessibilitySelected() && peer.isAccessibilitySelected())
precondition(a.updateSnapshot(update(primary, excluded)))
precondition(row(a, "General") === general && general.isAccessibilitySelected())
precondition(!controls(a.root).contains { $0.accessibilityLabel() == "Synthetic Account" })
precondition(!a.updateSnapshot(initial))
precondition(a.updateSnapshot(update(primary, excluded, admitted: false)))
precondition(!row(a, "Privacy").isEnabled)
precondition(nav.perform(.openSiteTransparency, from: nav.snapshot.scope, current: excluded, admitted: true))
precondition(a.updateSnapshot(update(primary, excluded)))
row(a, "Back to General").performClick(nil)
settle()
precondition(first.count == 1 && primary.perform(first.removeFirst(), current: excluded, admitted: true))
precondition(nav.snapshot.detailBackLabel == nil)
precondition(a.updateSnapshot(update(primary, excluded)))
row(a, "Privacy").performClick(nil)
precondition(a.updateSnapshot(update(primary, excluded)))
settle()
precondition(first.count == 1 && !primary.perform(first.removeFirst(), current: excluded, admitted: true))
precondition(nav.snapshot.selected == .general)
row(a, "Profiles").performClick(nil)
primary.retire()
precondition(a.close() == nil && !a.updateSnapshot(initial))
row(b, "App Icon").performClick(nil)
settle()
precondition(first.isEmpty && second.count == 1)
precondition(sibling.perform(second.removeFirst(), current: windows, admitted: true))
precondition(other.snapshot.selected == .icon)
precondition(b.updateSnapshot(update(sibling, windows)))
precondition(row(b, "App Icon").isAccessibilitySelected())
sibling.retire()
precondition(b.close() == nil)
print("PASS Settings AppKit roots, scoped snapshots, selection, intent routing and retirement")
