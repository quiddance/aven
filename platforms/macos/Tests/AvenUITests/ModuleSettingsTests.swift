import AppKit
import AvenCore
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
final class ModuleSettingsTests: XCTestCase {
    private struct Pane: View {
        let mounted: Bool
        let scheme: ColorScheme
        var account: ModuleAccount?
        let navigate: () -> Void

        var body: some View {
            ScrollView {
                VStack {
                    if mounted {
                        if let account {
                            ModuleSettingsSections(
                                account: account, requestPage: { _ in XCTFail("Unexpected billing request") },
                                showShortcuts: navigate)
                        } else {
                            ModuleSettingsSections(showShortcuts: navigate)
                        }
                    }
                }
            }
            .environment(\.colorScheme, scheme)
        }
    }

    private func settle(_ page: NSView) {
        for _ in 0..<5 {
            page.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.012))
        }
    }

    #if AVEN_MODULES
        func testNarrowPairingEditorKeepsDigitsWhenCountdownChanges() throws {
            _ = NSApplication.shared
            var state = AccountDisplay(.enterCode)
            state.seconds = 109
            let page = NSHostingView(rootView: AccountSurface(display: state))
            page.sizingOptions = []
            page.frame = NSRect(x: 0, y: 0, width: 320, height: 440)
            settle(page)
            func editor(_ parent: NSView) -> NSTextField? {
                if let field = parent as? NSTextField, field.isEditable { return field }
                return parent.subviews.lazy.compactMap(editor).first
            }
            let field = try XCTUnwrap(editor(page))
            let bounds = field.convert(field.bounds, to: page)
            XCTAssertTrue(bounds.width >= 260 && bounds.maxX <= page.bounds.maxX && bounds.height >= 48)
            XCTAssertFalse(try XCTUnwrap(page.moduleButton("Continue")).isEnabled)
            field.stringValue = "0123"
            field.delegate?.controlTextDidChange?(
                Notification(name: NSControl.textDidChangeNotification, object: field))
            settle(page)
            state.seconds = 108
            page.rootView = AccountSurface(display: state)
            settle(page)
            XCTAssertTrue(editor(page) === field)
            XCTAssertEqual(field.stringValue, "0123")
            XCTAssertTrue(page.hasModuleLabel("1:48"))
            field.stringValue = "01234567"
            field.delegate?.controlTextDidChange?(
                Notification(name: NSControl.textDidChangeNotification, object: field))
            settle(page)
            XCTAssertTrue(try XCTUnwrap(page.moduleButton("Continue")).isEnabled)
        }

        func testIndependentIdentityUsesSharedAccountViews() throws {
            _ = NSApplication.shared
            guard AccountPolicy.primary.isEmpty else { return }
            XCTAssertNil(BrowserModules.accountTitle)
            XCTAssertNil(AccountPolicy.current.origins)
            var setup = AccountDisplay(.empty)
            setup.recovery = true
            setup.canPair = true
            let page = NSHostingView(rootView: AccountSurface(display: setup))
            page.sizingOptions = []
            page.frame = NSRect(x: 0, y: 0, width: 320, height: 420)
            settle(page)
            XCTAssertNotNil(page.moduleButton("Create account…"))
            XCTAssertNotNil(page.moduleButton("Use invitation…"))
            XCTAssertNotNil(page.moduleButton("Recover account…"))
            var state = AccountDisplay(.devices)
            state.name = "Studio"
            state.canPair = true
            state.administer = true
            state.rename = true
            state.devices = [.init(nil, id: "one", rights: 7)]
            let devices = NSHostingView(rootView: AccountSurface(display: state))
            devices.sizingOptions = []
            devices.frame = NSRect(x: 0, y: 0, width: 320, height: 540)
            settle(devices)
            XCTAssertNotNil(devices.moduleButton("Add device…"))
            XCTAssertNotNil(devices.moduleButton("Rename…"))
            devices.moduleButton("Permissions…")?.performClick(nil)
            settle(devices)
            XCTAssertNotNil(devices.moduleButton("Save permissions"))
            XCTAssertNil(devices.moduleButton("Remove device…"))
            devices.moduleButton("Cancel")?.performClick(nil)
            settle(devices)
            XCTAssertNotNil(devices.moduleButton("Done"))
        }
    #endif

    #if AVEN_EXAMPLE_MODULES
        func testStatusProjectionAndRevocation() throws {
            _ = NSApplication.shared
            func pane(_ account: ModuleAccount) -> Pane {
                Pane(mounted: true, scheme: .light, account: account) {}
            }
            let page = NSHostingView(rootView: pane(.excluded))
            page.sizingOptions = []
            page.frame = NSRect(x: 0, y: 0, width: 550, height: 600)
            settle(page)
            XCTAssertNil(page.moduleButton("Show details"))
            XCTAssertFalse(page.hasModuleLabel("Account unverified"))
            page.rootView = pane(ModuleAccount(provider: .inactive, snapshot: .saved))
            settle(page)
            XCTAssertTrue(page.hasModuleLabel("Account unverified"))
            let device = ManagedDevice(id: "test-device", rights: 7)
            let membership = try ManagedMembership(
                current: device, devices: [device], revision: 1, generation: 1,
                service: "test-service", active: true,
                checkpoint: ManagedCheckpoint(identity: "test-id", head: "test-head"))
            page.rootView = pane(ModuleAccount(provider: .inactive, snapshot: .connected(membership)))
            settle(page)
            XCTAssertTrue(page.hasModuleLabel("Subscription active"))
            XCTAssertFalse(page.hasModuleLabel("Account unverified"))
            page.rootView = pane(.excluded)
            settle(page)
            XCTAssertFalse(page.hasModuleLabel("Subscription active"))
            XCTAssertNil(page.moduleButton("Show details"))
            page.rootView = Pane(mounted: false, scheme: .light) {}
            settle(page)
        }
    #endif

    func testGeneralSlot() throws {
        let example = ProcessInfo.processInfo.environment["AVEN_TEST_EXAMPLE_MODULES"] == "1"
        #if AVEN_MODULES
            try XCTSkipUnless(example, "This test exercises the public module example.")
        #else
            XCTAssertFalse(example, "The requested example did not link")
        #endif
        _ = NSApplication.shared
        var navigations = 0
        func pane(_ mounted: Bool = true, _ scheme: ColorScheme = .light) -> Pane {
            Pane(mounted: mounted, scheme: scheme) { navigations += 1 }
        }
        let page = NSHostingView(rootView: pane())
        page.sizingOptions = []
        page.frame = NSRect(x: 0, y: 0, width: 550, height: 500)
        settle(page)
        XCTAssertNil(page.window)
        #if AVEN_MODULES
            let toggle = try XCTUnwrap(page.moduleButton("Show details"))
            let action = try XCTUnwrap(page.moduleButton("Open Keyboard Shortcuts"))
            XCTAssertTrue(page.hasModuleLabel("Current appearance: Light"))
            XCTAssertEqual(toggle.state, .off)
            toggle.performClick(nil)
            settle(page)
            let detail = try XCTUnwrap(page.moduleDetail)
            let height = detail.frame.height
            page.rootView = pane(true, .dark)
            page.frame.size.width = 290
            settle(page)
            XCTAssertTrue(page.hasModuleLabel("Current appearance: Dark"))
            XCTAssertTrue(toggle === page.moduleButton("Show details"))
            XCTAssertGreaterThan(detail.frame.height, height)
            action.performClick(nil)
            settle(page)
            XCTAssertEqual(navigations, 1)
            toggle.performClick(nil)
            settle(page)
            XCTAssertNil(page.moduleDetail)
            page.rootView = pane(false)
            settle(page)
            XCTAssertFalse(toggle.isDescendant(of: page))
            XCTAssertFalse(action.isDescendant(of: page))
            page.rootView = pane()
            settle(page)
            let fresh = try XCTUnwrap(page.moduleButton("Show details"))
            XCTAssertFalse(toggle === fresh)
            XCTAssertEqual(fresh.state, .off)
            XCTAssertEqual(navigations, 1)
        #else
            XCTAssertNil(page.moduleButton("Show details"))
            XCTAssertNil(page.moduleButton("Open Keyboard Shortcuts"))
            XCTAssertEqual(navigations, 0)
        #endif
    }
}

extension NSView {
    fileprivate var moduleChildren: [NSView] {
        subviews.flatMap { [$0] + $0.moduleChildren }
    }

    fileprivate func moduleButton(_ title: String) -> NSButton? {
        moduleChildren.compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    fileprivate func hasModuleLabel(_ title: String) -> Bool {
        moduleChildren.compactMap { $0 as? NSTextField }.contains { $0.stringValue == title }
    }

    fileprivate var moduleDetail: NSTextField? {
        moduleChildren.compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("This example follows") }
    }
}
