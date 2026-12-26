import AppKit
import AvenCore
import SwiftUI
import XCTest

@testable import AvenUI
@testable import AvenKit

final class BrowserImportReviewTests: XCTestCase {
    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ value: Any, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: value).write(to: file)
    }

    private func chromium(_ library: URL, source: LocalBrowserImport.Source, count: Int, profiles: Int = 1) throws
        -> LocalBrowserImport
    {
        let root = library.appendingPathComponent(
            source == .arc ? "Application Support/Arc/User Data" : "Application Support/Google/Chrome")
        if source == .arc {
            let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("../../../../tools/fixtures/arc-import-sidebar.json").standardizedFileURL
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data(contentsOf: fixture).write(
                to: root.deletingLastPathComponent().appendingPathComponent("StorableSidebar.json"))
        }
        for profile in 0..<profiles {
            var settings = [String: Any]()
            for item in 0..<count {
                let letters = Array("abcdefghijklmnop")
                let id = String(repeating: "a", count: 30) + String(letters[item / 16]) + String(letters[item % 16])
                let name =
                    item == 0
                    ? "A longer extension name for reviewing page layout and wrapping"
                    : "Fixture extension \(profile * count + item + 1)"
                settings[id] = [
                    "manifest": ["name": name], "from_webstore": item % 13 != 12,
                    "location": item % 13 == 12 ? 4 : 1, "disable_reasons": item == 1 ? [1] : [],
                ]
            }
            let directory = root.appendingPathComponent(profile == 0 ? "Default" : "Profile 2")
            try write(
                ["extensions": ["settings": settings]], to: directory.appendingPathComponent("Secure Preferences"))
            if source == .arc {
                try write(
                    [
                        "roots": [
                            "bookmark_bar": [
                                "type": "folder", "name": "Bookmarks Bar",
                                "children": [
                                    ["type": "url", "name": "Saved link", "url": "https://example.test/bookmark"]
                                ],
                            ]
                        ]
                    ], to: directory.appendingPathComponent("Bookmarks"))
                for file in ["History", "Login Data", "Cookies"] {
                    try Data([1]).write(to: directory.appendingPathComponent(file))
                }
            }
        }
        return LocalBrowserImport(source: source, library: library, includeProfileData: true)
    }

    @MainActor
    func testConfirmationRejectsHeldReturnAndDoubleClicks() throws {
        for repeated in [false, true] {
            let key = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                    isARepeat: repeated, keyCode: 36))
            let click = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                    context: nil, eventNumber: 1, clickCount: repeated ? 2 : 1, pressure: 1))
            XCTAssertEqual(BrowserImportApproval.acceptsConfirmation(key), !repeated)
            XCTAssertEqual(BrowserImportApproval.acceptsConfirmation(click), !repeated)
        }
        XCTAssertTrue(
            BrowserImportApproval.acceptsConfirmation(nil), "Allow assistive activation without a mouse event")
    }

    @MainActor
    func testChromeBookmarksOffscreen() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Application Support/Google/Chrome/Default")
        func save(_ label: String, _ file: String) throws {
            try write(
                [
                    "roots": [
                        "bookmark_bar": [
                            "name": "Saved", "type": "folder",
                            "children": [
                                ["name": label, "type": "url", "url": "https://\(label).example/"]
                            ],
                        ]
                    ]
                ], to: folder.appendingPathComponent(file))
        }
        func capture(_ view: some View, _ name: String) throws {
            let host = NSHostingView(rootView: view.frame(width: 740, height: 540))
            XCTAssertNil(host.window)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.size, CGSize(width: 740, height: 540))
            if let path = ProcessInfo.processInfo.environment["AVEN_CHROME_RENDERS"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: path).appendingPathComponent("\(name).png"))
            }
        }
        try save("local", "Bookmarks")
        try save("account", "AccountBookmarks")
        let source = LocalBrowserImport(source: .chrome, library: root, includeProfileData: false)
        XCTAssertEqual(source.preview().bookmarks?.chromeStores, [.local, .account])
        try capture(review(source), "combined")
        try Data("invalid".utf8).write(to: folder.appendingPathComponent("AccountBookmarks"))
        XCTAssertEqual(source.preview().bookmarks?.chromeStores, [.local])
        try capture(review(source), "partial")
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let report = await store.importArc(try XCTUnwrap(source.chrome), categories: [.bookmarks])
        let results = BrowserImportResults(report: report, finishTitle: "Done", onBack: {}, onFinish: {})
        XCTAssertEqual(results.title, "Import finished with issues")
        try capture(results, "results")
    }

    @MainActor
    func testEncryptedDataReviewWithoutAWindow() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try chromium(root, source: .arc, count: 1)
        let preview = source.preview()
        XCTAssertFalse(review(source, selected: Set(source.defaultCategories)).needsApproval)
        for selected: Set<BrowserImportCategory> in [[.passwords], [.cookies], [.bookmarks, .passwords, .cookies]] {
            XCTAssertTrue(review(source, selected: selected).needsApproval)
            let plan = source.selection(
                preview: preview, categories: selected, extensions: [], copySettings: false, diaPins: [])
            var activity = ImportActivity()
            XCTAssertNil(activity.review(plan))
            let approval = try XCTUnwrap(activity.approval)
            XCTAssertEqual(approval.service, "Arc Safe Storage")
            for standalone in [true, false] {
                let view = BrowserImportApproval(approval: approval, importOnly: standalone) { _ in
                    XCTFail("Rendering must never confirm an import")
                }
                let skipTitle = standalone ? "Cancel Import" : "Skip Import"
                XCTAssertEqual(view.skipTitle, selected.contains(.bookmarks) ? "Import Other Data Only" : skipTitle)
                let width: CGFloat = standalone ? 840 : 640
                let host = NSHostingView(rootView: view.frame(width: width, height: 540))
                XCTAssertNil(host.window)
                host.setFrameSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.bounds.width, width, accuracy: 0.5)
                XCTAssertEqual(host.bounds.height, 540, accuracy: 0.5)
                if let path = ProcessInfo.processInfo.environment["AVEN_IMPORT_REVIEW_RENDERS"] {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let name = selected.count > 1 ? "both" : selected.contains(.cookies) ? "cookies" : "passwords"
                    let url = URL(fileURLWithPath: path).appendingPathComponent("approval-\(name)-\(Int(width)).png")
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
                }
            }
        }
    }

    @MainActor
    func testSkippingProtectedDataAppliesOnlyReviewedBookmarks() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try chromium(root, source: .arc, count: 1)
        let selection = source.selection(
            preview: source.preview(), categories: [.bookmarks, .cookies, .passwords, .extensions],
            extensions: [], copySettings: true, diaPins: [])
        var activity = ImportActivity()
        XCTAssertNil(activity.review(selection))
        let approval = try XCTUnwrap(activity.approval)
        let categories = try XCTUnwrap(activity.resolve(approval, decision: .skip, currentSelection: selection))
        guard categories == [.bookmarks] else { return XCTFail("Only bookmarks should remain") }
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let report = await store.importArc(try XCTUnwrap(source.arc), categories: categories)
        XCTAssertFalse(report.hasFailures)
        XCTAssertEqual(report.profiles.flatMap(\.rows).map(\.category), [.bookmarks])
        XCTAssertEqual(store.workspace.spaces.last?.tabs.map(\.title), ["Saved link"])
    }

    @MainActor
    func testCategoryColumnsStayBetweenOneAndThree() {
        XCTAssertEqual(BrowserImportReview.categoryColumnCount(width: 784, items: 5), 3)
        XCTAssertEqual(BrowserImportReview.categoryColumnCount(width: 584, items: 5), 2)
        XCTAssertEqual(BrowserImportReview.categoryColumnCount(width: 400, items: 5), 1)
        XCTAssertEqual(BrowserImportReview.categoryColumnCount(width: 1400, items: 5), 3)
        XCTAssertEqual(BrowserImportReview.categoryColumnCount(width: 784, items: 1), 1)
    }

    @MainActor
    func testBulkExtensionSelectionIncludesHiddenEligibleItemsAcrossProfiles() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let source = try chromium(library, source: .chrome, count: 24, profiles: 2)
        let preview = source.preview()
        let eligible = Set(preview.extensions.filter { $0.unavailableReason == nil }.map(\.id))
        let unavailable = Set(preview.extensions.filter { $0.unavailableReason != nil }.map(\.id))
        XCTAssertGreaterThan(eligible.count, 9)
        XCTAssertFalse(unavailable.isEmpty)
        var categories = Set<LocalBrowserImport.Category>()
        var extensions: Set<String> = ["unrelated-source"]
        var settings = false
        var view = BrowserImportReview(
            importer: source, preview: preview, destination: "Personal",
            checkedCategories: Binding(get: { categories }, set: { categories = $0 }),
            checkedExtensions: Binding(get: { extensions }, set: { extensions = $0 }),
            extensionSettings: Binding(get: { settings }, set: { settings = $0 }), diaPins: .constant([]),
            onBack: {}, onCancel: {}, onImport: {})
        XCTAssertFalse(view.allExtensionsChecked)
        view.toggleAllExtensions()
        XCTAssertEqual(extensions, eligible.union(["unrelated-source"]))
        XCTAssertTrue(extensions.isDisjoint(with: unavailable))
        XCTAssertEqual(categories, [.extensions])
        XCTAssertTrue(view.allExtensionsChecked)
        XCTAssertTrue(view.canImport)
        XCTAssertFalse(settings)
        view.toggleAllExtensions()
        XCTAssertEqual(extensions, ["unrelated-source"])
        XCTAssertFalse(view.canImport)
        view.applying = true
        view.toggleAllExtensions()
        XCTAssertEqual(extensions, ["unrelated-source"])
        view.applying = false
        view.toggleAllExtensions()
        categories = []
        XCTAssertFalse(view.allExtensionsChecked)
        view.toggleAllExtensions()
        XCTAssertTrue(view.allExtensionsChecked)
    }

    private func zen(_ library: URL, spaces count: Int) throws -> LocalBrowserImport {
        let spaces = (0..<count).map { index in
            [
                "uuid": "space-\(index)",
                "name": index == 0
                    ? "A long workspace name that should wrap and remain readable in this review"
                    : "Project \(index + 1)", "containerTabId": index % 3,
            ] as [String: Any]
        }
        let tabs = (0..<count).flatMap { index in
            (0..<5).map { tab in
                [
                    "zenWorkspace": "space-\(index)", "zenSyncId": "tab-\(index)-\(tab)", "pinned": tab < 3,
                    "userContextId": index % 3,
                    "entries": [["url": "https://example.test/\(index)/\(tab)", "title": "Fixture tab"]],
                ] as [String: Any]
            }
        }
        try write(
            ["spaces": spaces, "tabs": tabs],
            to: library.appendingPathComponent("Application Support/zen/Profiles/fixture/zen-sessions.jsonlz4"))
        return LocalBrowserImport(source: .zen, library: library, includeProfileData: false)
    }

    @MainActor
    private func review(
        _ source: LocalBrowserImport, preview: BrowserImportPreview? = nil,
        selected: Set<LocalBrowserImport.Category>? = nil
    ) -> BrowserImportReview {
        let metadata = preview ?? source.preview()
        return BrowserImportReview(
            importer: source, preview: metadata, destination: "Personal",
            checkedCategories: .constant(selected ?? Set(source.categories)),
            checkedExtensions: .constant(Set(metadata.extensions.filter { $0.unavailableReason == nil }.map(\.id))),
            extensionSettings: .constant(false), diaPins: .constant([]), onBack: {}, onCancel: {}, onImport: {})
    }

    @MainActor
    func testReadinessRequiresThePreviewAndAnEligibleSelection() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let source = try chromium(library, source: .chrome, count: 14)
        let preview = source.preview()
        var view = review(source, selected: [])
        XCTAssertFalse(view.canImport)
        view = review(source, selected: [.extensions])
        XCTAssertTrue(view.canImport)
        view = BrowserImportReview(
            importer: source, preview: nil, destination: "Personal",
            checkedCategories: .constant([.extensions]),
            checkedExtensions: .constant(Set(preview.extensions.map(\.id))),
            extensionSettings: .constant(false), diaPins: .constant([]), onBack: {}, onCancel: {}, onImport: {})
        XCTAssertFalse(view.canImport)
        let unavailable = try XCTUnwrap(preview.extensions.first { $0.unavailableReason != nil })
        view = BrowserImportReview(
            importer: source, preview: preview, destination: "Personal",
            checkedCategories: .constant([.extensions]), checkedExtensions: .constant([unavailable.id]),
            extensionSettings: .constant(false), diaPins: .constant([]), onBack: {}, onCancel: {}, onImport: {})
        XCTAssertFalse(view.canImport)
        view = review(source, selected: [.extensions]); view.applying = true
        XCTAssertFalse(view.canImport)
    }

    @MainActor
    func testSparseMixedLargeAndNarrowReviewsFitAndKeepActionsOutsideScrolling() async throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let chrome = try chromium(library, source: .chrome, count: 2)
        try await capture(review(chrome), name: "small", size: OnboardingView.windowSize)
        let arcLibrary = library.appendingPathComponent("arc")
        let arc = try chromium(arcLibrary, source: .arc, count: 24, profiles: 2)
        try await capture(review(arc), name: "mixed-top", size: OnboardingView.windowSize)
        try await capture(review(arc), name: "mixed-bottom", size: OnboardingView.windowSize, bottom: true)
        try await capture(review(arc), name: "narrow-top", size: NSSize(width: 640, height: 540))
        let many = try zen(library.appendingPathComponent("zen"), spaces: 32)
        try await capture(review(many), name: "many-spaces", size: OnboardingView.windowSize)
        try await capture(review(arc), name: "narrow", size: NSSize(width: 640, height: 540), bottom: true)
        try await capture(review(arc, selected: []), name: "unselected", size: OnboardingView.windowSize)
        let preview = arc.preview()
        let partial = BrowserImportReview(
            importer: arc, preview: preview, destination: "Personal",
            checkedCategories: .constant(Set(arc.categories)),
            checkedExtensions: .constant(Set(preview.extensions.prefix(2).map(\.id))),
            extensionSettings: .constant(true), diaPins: .constant([]), cancelTitle: "Skip Import", onBack: {},
            onCancel: {}, onImport: {})
        try await capture(partial, name: "onboarding-partial", size: OnboardingView.windowSize, bottom: true)
        try await capture(
            partial, name: "onboarding-partial-narrow", size: NSSize(width: 640, height: 540), bottom: true)
        var disabled = partial
        disabled.applying = true
        try await capture(disabled, name: "disabled", size: OnboardingView.windowSize, bottom: true)
        let preparing = BrowserImportReview(
            importer: chrome, preview: nil, destination: "Personal",
            checkedCategories: .constant([.extensions]), checkedExtensions: .constant([]),
            extensionSettings: .constant(false), diaPins: .constant([]),
            onBack: {}, onCancel: {}, onImport: {})
        try await capture(preparing, name: "loading", size: OnboardingView.windowSize)
    }

    @MainActor
    func testTrailingExtensionCheckboxAndLabelToggleOnceInBothFlowsAndRespectDisabledState() async throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let source = try chromium(library, source: .chrome, count: 2)
        let preview = source.preview()
        let first = try XCTUnwrap(preview.extensions.first?.id)
        let eligible = Set(preview.extensions.map(\.id))
        for (cancel, applying) in [("Cancel", false), ("Skip Import", false), ("Cancel", true)] {
            var extensions = eligible
            var categories: Set<LocalBrowserImport.Category> = [.extensions]
            let view = BrowserImportReview(
                importer: source, preview: preview, destination: "Personal",
                checkedCategories: Binding(get: { categories }, set: { categories = $0 }),
                checkedExtensions: Binding(get: { extensions }, set: { extensions = $0 }),
                extensionSettings: .constant(false), diaPins: .constant([]), applying: applying, cancelTitle: cancel,
                onBack: {}, onCancel: {}, onImport: {})
            let (window, host) = mount(view, size: OnboardingView.windowSize)
            defer { window.contentView = nil; window.close() }
            window.makeKeyAndOrderFront(nil)
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            func click(_ x: CGFloat, _ y: CGFloat) throws {
                let point = host.convert(CGPoint(x: x, y: host.isFlipped ? y : host.bounds.height - y), to: nil)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = try XCTUnwrap(
                        NSEvent.mouseEvent(
                            with: type, location: point, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                    )
                    window.sendEvent(event)
                }
            }
            try click(393, 212)
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(extensions.contains(first), applying, "The trailing checkbox must toggle exactly once")
            try click(110, 212)
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(extensions, eligible, "The visible extension label must still toggle its checkbox")
            try click(804, 139)
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(categories.contains(.extensions), applying)
            XCTAssertEqual(extensions, eligible, "Hiding the section must retain individual choices")
        }
    }

    @MainActor
    func testDiaProfilesOffscreen() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let export = root.appendingPathComponent("dia.md")
        let text = """
            # Personal
            ## Favorites
            - https://one.example/
            ## Tabs
            - https://two.example/
            # Studio
            ## Tabs
            - https://three.example/
            - https://four.example/
            """
        try Data(text.utf8).write(to: export)
        let folder = root.appendingPathComponent("Application Support/Dia/User Data/Profile 2")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1]).write(to: folder.appendingPathComponent("History"))
        let plan = LocalBrowserImport(source: .dia, library: root, includeProfileData: true, diaExport: export)
        let preview = plan.preview()
        let meta = try XCTUnwrap(preview.diaProfileReview)
        var mapping = [UUID: String]()
        let binding = Binding(get: { mapping }, set: { mapping = $0 })
        let picker = DiaProfilePicker(
            review: meta, spaces: preview.spaces, selection: binding, pinCounts: [:], counts: { _, _ in "" },
            destinations: meta.destinations([:], selectedSources: []))
        let first = picker.profile(for: preview.spaces[0].id)
        let last = picker.profile(for: preview.spaces[1].id)
        XCTAssertNil(first.wrappedValue)
        XCTAssertNil(last.wrappedValue)
        for width: CGFloat in [840, 640] {
            if width == 640 { last.wrappedValue = "Profile 2" }
            var view = review(plan, preview: preview)
            view.diaProfiles = binding
            let host = NSHostingView(rootView: view.frame(width: width, height: 540))
            XCTAssertNil(host.window)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.size, CGSize(width: width, height: 540))
            if let path = ProcessInfo.processInfo.environment["AVEN_DIA_PROFILE_RENDERS"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let url = URL(fileURLWithPath: path).appendingPathComponent("dia-\(Int(width)).png")
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
            }
        }
        XCTAssertNil(first.wrappedValue)
        XCTAssertEqual(last.wrappedValue, "Profile 2")
        last.wrappedValue = nil
        XCTAssertTrue(mapping.isEmpty)
    }

    @MainActor
    func testDiaPinBindingKeepsDuplicatesIndependentAcrossPages() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let export = root.appendingPathComponent("dia.md")
        let text = "# Work\n## Tabs\n" + String(repeating: "- https://example.test/\n", count: 11)
        try Data(text.utf8).write(to: export)
        let source = LocalBrowserImport(source: .dia, library: root, includeProfileData: false, diaExport: export)
        let review = try XCTUnwrap(source.preview().diaPinReview)
        var pins = Set<UUID>()
        let picker = DiaPinPicker(review: review, selection: Binding(get: { pins }, set: { pins = $0 }))
        let first = picker.checked(try XCTUnwrap(review.entries.first))
        let last = picker.checked(try XCTUnwrap(review.entries.last))
        XCTAssertFalse(first.wrappedValue)
        last.wrappedValue = true
        first.wrappedValue = true
        XCTAssertEqual(pins.count, 2)
        first.wrappedValue = false
        XCTAssertTrue(last.wrappedValue)
        XCTAssertEqual(pins.count, 1)
        XCTAssertNil(try chromium(root, source: .chrome, count: 1).preview().diaPinReview)
    }

    @MainActor
    func testDiaPinPickerFitsNarrowReviewWithoutAWindow() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let export = root.appendingPathComponent("dia.md")
        let text = """
            # Personal
            ## Tabs
            - https://news.example.test/today
            - https://books.example.test/reading-list
            # Work
            ## Tabs
            - https://docs.example.test/projects/summer-release/design-and-engineering/notes/overview?tab=latest
            - https://calendar.example.test/week
            """
        try Data(text.utf8).write(to: export)
        let source = LocalBrowserImport(source: .dia, library: root, includeProfileData: false, diaExport: export)
        let review = try XCTUnwrap(source.preview().diaPinReview)
        let selected = try XCTUnwrap(review.entries.last?.id)
        for width in [CGFloat(420), 640] {
            let host = NSHostingView(
                rootView: DiaPinPicker(review: review, selection: .constant([selected]), expanded: true)
                    .padding(20).frame(width: width).onboardingSurface())
            XCTAssertNil(host.window)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.bounds.width, width, accuracy: 0.5)
            XCTAssertGreaterThan(host.bounds.height, 200)
            if let path = ProcessInfo.processInfo.environment["AVEN_IMPORT_REVIEW_RENDERS"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let url = URL(fileURLWithPath: path).appendingPathComponent("dia-pins-\(Int(width)).png")
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
            }
        }
    }

    @MainActor
    func testDiaReviewFitsProfileNoticeAndExportLimits() async throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let profile = library.appendingPathComponent("Application Support/Dia/User Data/Default")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        for file in ["History", "Login Data", "Cookies"] {
            try Data([1]).write(to: profile.appendingPathComponent(file))
        }
        let export = library.appendingPathComponent("dia.md")
        try Data(
            "# Home\n## Favorites\n- https://example.test\n## Tabs\n- https://example.test/ordinary\n### Project\n- https://example.test/project\n# Work\n## Tabs\n"
                .utf8
        ).write(to: export)
        let importer = LocalBrowserImport(source: .dia, library: library, includeProfileData: true, diaExport: export)
        try await capture(review(importer), name: "dia-review", size: OnboardingView.windowSize)
        try await capture(review(importer), name: "dia-narrow", size: NSSize(width: 640, height: 540), bottom: true)
    }

    @MainActor
    func testMigrationSetupAndProgressScreensFitAtNormalAndNarrowWidths() async throws {
        let options = BrowserMigrationOptions()
        for step in [BrowserMigrationStep.blocking, .defaultBrowser, .search] {
            let view = BrowserMigrationSetup(
                step: step, options: .constant(options), isDefault: false, defaultAvailable: true,
                cancelTitle: "Skip Setup",
                onMakeDefault: {}, onBack: {}, onCancel: {}, onNext: {})
            try await capture(view, name: "setup-\(step)", size: OnboardingView.windowSize)
            if step == .search {
                try await capture(view, name: "setup-search-narrow", size: NSSize(width: 640, height: 540))
            }
        }
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let source = try chromium(library, source: .arc, count: 2)
        let summary = review(source)
        try await capture(summary, name: "setup-import-summary", size: OnboardingView.windowSize)
        try await capture(summary, name: "setup-import-summary-bottom", size: OnboardingView.windowSize, bottom: true)
        var progress = BrowserImportProgress(
            source: source, categories: [.spaces, .history, .passwords, .cookies, .extensions], extensions: [])
        progress.receive(.authorizing([.passwords, .cookies]))
        progress.receive(.authorized([.passwords, .cookies], granted: false))
        progress.receive(.started(.category(.spaces)))
        progress.receive(.finished(.category(.spaces), failed: false))
        progress.receive(.started(.category(.history)))
        try await capture(
            BrowserMigrationProgressView(source: "Arc", progress: progress), name: "setup-progress",
            size: OnboardingView.windowSize)
        var onlySetup = BrowserImportProgress(source: nil, categories: [], extensions: [])
        onlySetup.receive(.started(.setup))
        try await capture(
            BrowserMigrationProgressView(source: "Aven", progress: onlySetup, setupOnly: true),
            name: "setup-only-progress", size: OnboardingView.windowSize)
    }

    @MainActor
    func testMigrationSetupKeyboardDoesNotChangePreferencesUntilConfirmation() async throws {
        var options = BrowserMigrationOptions()
        var back = 0, next = 0, defaultRequests = 0
        let view = BrowserMigrationSetup(
            step: .search, options: Binding(get: { options }, set: { options = $0 }),
            isDefault: false, defaultAvailable: true,
            onMakeDefault: { defaultRequests += 1 }, onBack: { back += 1 }, onCancel: {}, onNext: { next += 1 })
        let (window, _) = mount(view, size: OnboardingView.windowSize)
        defer { window.contentView = nil; window.close() }
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(100))
        try send("\u{1b}", code: 53, window: window)
        try send("\r", code: 36, window: window)
        XCTAssertEqual(back, 1)
        XCTAssertEqual(next, 1)
        XCTAssertEqual(defaultRequests, 0)
        XCTAssertEqual(options.searchEngine, .duckDuckGo)
    }

    @MainActor
    func testBackAndImportKeyboardActionsAreExplicit() async throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let source = try zen(library, spaces: 1)
        var back = 0, imported = 0
        let view = BrowserImportReview(
            importer: source, preview: source.preview(), destination: "Personal",
            checkedCategories: .constant([.spaces]), checkedExtensions: .constant([]),
            extensionSettings: .constant(false), diaPins: .constant([]),
            onBack: { back += 1 }, onCancel: {}, onImport: { imported += 1 })
        let (window, _) = mount(view, size: OnboardingView.windowSize)
        defer { window.contentView = nil; window.close() }
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(100))
        try send("\u{1b}", code: 53, window: window)
        XCTAssertEqual(back, 1)
        XCTAssertEqual(imported, 0)
        try send("\r", code: 36, window: window)
        XCTAssertEqual(imported, 1)
    }

    @MainActor
    private func send(_ characters: String, code: UInt16, window: NSWindow) throws {
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: code))
        NSApplication.shared.sendEvent(event)
    }

    @MainActor
    private func mount(_ view: some View, size: NSSize) -> (NSWindow, NSView) {
        let host = NSHostingView(
            rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark).background(
                Color(red: 0.055, green: 0.075, blue: 0.095)))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host; window.orderBack(nil)
        return (window, host)
    }

    @MainActor
    private func capture(_ view: some View, name: String, size: NSSize, bottom: Bool = false) async throws {
        let (window, host) = mount(view, size: size)
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.bounds.size, size)
        func descendants(_ node: NSView) -> [NSView] { [node] + node.subviews.flatMap(descendants) }
        if name != "loading" {
            let scroll = try XCTUnwrap(descendants(host).compactMap { $0 as? NSScrollView }.first)
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertLessThan(scroll.bounds.height, host.bounds.height)
            XCTAssertLessThanOrEqual(document.bounds.width, scroll.contentView.bounds.width + 0.5)
            if bottom {
                scroll.contentView.scroll(
                    to: NSPoint(x: 0, y: max(0, document.bounds.height - scroll.contentView.bounds.height)))
                scroll.reflectScrolledClipView(scroll.contentView)
                host.layoutSubtreeIfNeeded()
            }
        }
        if let folder = ProcessInfo.processInfo.environment["AVEN_IMPORT_REVIEW_RENDERS"] {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let path = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
            try FileManager.default.createDirectory(
                at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: path)
        }
    }
}
