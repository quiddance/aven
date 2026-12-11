import AppKit
import SwiftUI
import XCTest

@testable import AvenUI

final class OnboardingTests: XCTestCase {
    @MainActor
    func testExploreMenuRequiresADevelopmentBuildAndReplaysWithoutResettingWorkspace() throws {
        let application = NSApplication.shared
        let menus = (application.mainMenu, application.windowsMenu, application.helpMenu)
        let state = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = AvenWindowController(engine: nil, stateURL: state.appendingPathComponent("workspace.json"))
        defer {
            controller.shutdown()
            (application.mainMenu, application.windowsMenu, application.helpMenu) = menus
            try? FileManager.default.removeItem(at: state)
        }
        try controller.store.completeOnboarding()
        controller.presentAtLaunch()
        let fileMenu = try XCTUnwrap(application.mainMenu?.items.first(where: { $0.title == "File" })?.submenu)
        XCTAssertTrue(fileMenu.items.contains { $0.title.hasPrefix("New Tab") })
        XCTAssertFalse(fileMenu.items.contains { $0.title.hasPrefix("New Document") })
        let before = controller.store.workspace
        let file = state.appendingPathComponent("workspace.json")
        let saved = try Data(contentsOf: file)
        let menu = NSMenu(title: "Development fixture")
        controller.addExploreMenuItem(to: menu, developmentBuild: false)
        XCTAssertTrue(menu.items.isEmpty)
        controller.addExploreMenuItem(to: menu, developmentBuild: true)
        #if DEBUG
            let item = try XCTUnwrap(menu.items.first)
            XCTAssertEqual(item.title, "Explore Aven…")
            XCTAssertTrue(controller.validateMenuItem(item))
            menu.performActionForItem(at: 0)
            let window = try XCTUnwrap(
                application.windows.first {
                    $0.title == "Getting Started with Aven" && $0.isVisible
                })
            XCTAssertTrue(controller.store.onboardingIntroPresented)
            XCTAssertTrue(controller.store.onboardingPresented)
            XCTAssertFalse(controller.window?.isVisible == true)
            XCTAssertEqual(controller.store.workspace, before)
            XCTAssertEqual(try Data(contentsOf: file), saved)
            controller.store.onboardingIntroPresented = false
            menu.performActionForItem(at: 0)
            XCTAssertFalse(controller.store.onboardingIntroPresented, "Reopening raises the existing flow")
            XCTAssertTrue(window.isVisible)
            controller.finishOnboarding()
            XCTAssertTrue(controller.window?.isVisible == true)
            XCTAssertEqual(controller.store.workspace, before)
        #else
            XCTAssertTrue(menu.items.isEmpty, "Release builds refuse even a development bundle marker")
            XCTAssertFalse(controller.responds(to: NSSelectorFromString("exploreAven")))
        #endif
    }

    @MainActor
    func testImportMenuReopensOnlyTheChooserAndCancelPreservesSetup() async throws {
        let application = NSApplication.shared
        let menus = (application.mainMenu, application.windowsMenu, application.helpMenu)
        let state = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = AvenWindowController(engine: nil, stateURL: state.appendingPathComponent("workspace.json"))
        defer {
            controller.shutdown()
            (application.mainMenu, application.windowsMenu, application.helpMenu) = menus
            try? FileManager.default.removeItem(at: state)
        }
        try controller.store.completeOnboarding()
        controller.presentAtLaunch()
        controller.store.onboardingIntroPresented = true
        let before = controller.store.workspace
        let menu = try XCTUnwrap(application.mainMenu?.items.first?.submenu)
        let importItem = menu.indexOfItem(withTitle: "Import from Another Browser…")
        XCTAssertGreaterThanOrEqual(importItem, 0)
        guard importItem >= 0 else { return }
        menu.performActionForItem(at: importItem)
        try await Task.sleep(for: .milliseconds(300))
        let settings = try XCTUnwrap(application.windows.first { $0.title == "Aven Settings" && $0.isVisible })
        let sheet = try XCTUnwrap(settings.attachedSheet)
        let content = try XCTUnwrap(sheet.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertEqual(content.bounds.width, OnboardingView.windowSize.width, accuracy: 1)
        XCTAssertTrue(controller.window?.isVisible == true)
        XCTAssertFalse(controller.store.onboardingPresented)
        XCTAssertTrue(controller.store.onboardingIntroPresented)
        if let output = ProcessInfo.processInfo.environment["AVEN_IMPORT_RENDERS"] {
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let path = URL(fileURLWithPath: output).appendingPathComponent("standalone-import.png")
            try FileManager.default.createDirectory(
                at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: path)
        }
        let escape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sheet.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ))
        application.sendEvent(escape)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(settings.attachedSheet)
        XCTAssertEqual(controller.store.workspace, before)
        XCTAssertFalse(controller.store.onboardingPresented)
    }

    @MainActor
    func testFirstRunKeepsBrowserHiddenThroughReopenAndDefersExternalLinks() throws {
        let application = NSApplication.shared
        let menus = (application.mainMenu, application.windowsMenu, application.helpMenu)
        let state = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = AvenWindowController(engine: nil, stateURL: state.appendingPathComponent("workspace.json"))
        defer {
            controller.shutdown()
            (application.mainMenu, application.windowsMenu, application.helpMenu) = menus
            try? FileManager.default.removeItem(at: state)
        }
        let browser = try XCTUnwrap(controller.window)
        controller.store.updatePreferences { $0.externalLinksInGlance = false }
        controller.presentAtLaunch()
        let setup = try XCTUnwrap(application.windows.first { $0.title == "Getting Started with Aven" && $0.isVisible })
        let content = try XCTUnwrap(setup.contentView as? NSHostingView<OnboardingView>)
        XCTAssertTrue(content.safeAreaRegions.isEmpty)
        XCTAssertEqual(content.bounds.size, OnboardingView.windowSize)
        XCTAssertFalse(browser.isVisible)
        XCTAssertTrue(controller.store.onboardingIntroPresented)

        controller.store.onboardingIntroPresented = false
        controller.showFrontWindow()
        let link = try XCTUnwrap(URL(string: "https://onboarding.example/"))
        controller.openExternal(link, flags: [])
        XCTAssertTrue(setup.isVisible)
        XCTAssertFalse(browser.isVisible)
        XCTAssertTrue(controller.store.space.tabs.isEmpty)

        try controller.store.completeOnboarding()
        controller.finishOnboarding()
        XCTAssertFalse(setup.isVisible)
        XCTAssertTrue(browser.isVisible)
        XCTAssertEqual(controller.store.space.tabs.first?.url, link)

        let help = try XCTUnwrap(application.helpMenu)
        let gettingStarted = help.indexOfItem(withTitle: "Getting Started with Aven…")
        XCTAssertGreaterThanOrEqual(gettingStarted, 0)
        if gettingStarted >= 0 { help.performActionForItem(at: gettingStarted) }
        XCTAssertTrue(controller.store.onboardingPresented)
        XCTAssertFalse(browser.isVisible)
        controller.finishOnboarding()
        XCTAssertTrue(browser.isVisible)
    }

    func testDetectionChecksOnlySupportedApplicationsAndRejectsStaleOrNonApplicationPaths() throws {
        var identifiers = [String]()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let zen = root.appendingPathComponent("Custom Apps/Zen.app")
        let safari = root.appendingPathComponent("Safari.app")
        let chrome = root.appendingPathComponent("Chrome.app")
        let opera = root.appendingPathComponent("Missing Opera.app")
        for app in [zen, safari] {
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        }
        try Data().write(to: chrome)
        let result = ImportBrowser.installed { identifier in
            identifiers.append(identifier)
            return [
                "app.zen-browser.zen": zen, "com.apple.Safari": safari,
                "com.google.Chrome": chrome, "com.operasoftware.Opera": opera,
            ][identifier]
        }
        XCTAssertEqual(result, [.zen: zen, .safari: safari])
        XCTAssertEqual(
            Set(identifiers),
            [
                "company.thebrowser.Browser", "app.zen-browser.zen", "com.apple.Safari", "org.mozilla.firefox",
                "com.google.Chrome",
                "company.thebrowser.dia",
                "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "com.brave.Browser",
            ])
        XCTAssertEqual(identifiers.count, 9)
    }
    @MainActor
    func testDetectedApplicationsProvideUsableSystemIcons() {
        let browsers = ImportBrowser.installed {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
        XCTAssertNil(browsers[.other])
        for (browser, path) in browsers {
            let icon = NSWorkspace.shared.icon(forFile: path.path)
            XCTAssertTrue(icon.isValid, "Missing application icon for \(browser.rawValue)")
            XCTAssertGreaterThan(icon.size.width, 0)
            XCTAssertGreaterThan(icon.size.height, 0)
        }
        XCTAssertTrue(ImportBrowser.installed { _ in nil }.isEmpty)
    }

}
