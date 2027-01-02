import AvenCore
import Foundation
import XCTest
@testable import AvenCoreDesktopBridge

final class DesktopEssentialIconTests: XCTestCase {
    private typealias Source = DesktopDynamicPreview.Source
    private func workspace() throws -> Workspace {
        var workspace = Workspace()
        var page = AvenTab(
            url: try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/0/#inbox/secret")), title: "Mail",
            pinned: true)
        page.essential = true
        page.faviconData = Data([10, 20, 30])
        let other = AvenTab(url: page.url, title: "Reading")
        workspace.spaces[0].tabs = [page, other]
        workspace.spaces[0].selectedTabID = other.id
        return workspace
    }

    private func owner(_ workspace: Workspace, protected: Bool = false) throws -> DesktopWorkspace {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try JSONEncoder().encode(workspace).write(to: file, options: .withoutOverwriting)
        addTeardownBlock { try FileManager.default.removeItem(at: file) }
        return try DesktopWorkspace(path: file.path, supportsProtection: protected)
    }

    private func metadata(_ icon: DesktopSidebarIcon) throws -> IntegrationData {
        let text = String(decoding: icon.metadata, as: UTF8.self)
        XCTAssertFalse(text.contains("mail.google.com"))
        XCTAssertFalse(text.contains("secret"))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: icon.metadata) as? IntegrationData)
        XCTAssertEqual(
            Set(frame.keys),
            ["version", "window", "space", "presentation", "tab", "revision", "style", "kind", "icon", "label", "help"])
        return frame
    }

    func testDisplayPriorityAndByteBounds() throws {
        let model = try workspace()
        var page = model.spaces[0].tabs[0]
        let state = DesktopSidebarState(windowID: UUID(), spaceID: model.selectedSpaceID)
        let source = Source(state: state, admitted: true, host: .mac)
        func check(_ kind: String, _ key: String = "") throws {
            let icon = try XCTUnwrap(
                DesktopSidebarIcon(
                    page: page, source: source, presentation: UUID(), revision: 1, previewAvailable: true))
            let frame = try metadata(icon)
            XCTAssertEqual(frame.string("kind"), kind)
            XCTAssertEqual(frame.string("icon"), key)
            XCTAssertEqual(frame.string("help"), "Mail")
            XCTAssertEqual(icon.image.count, kind == "favicon" ? page.faviconData?.count ?? 0 : 0)
        }
        page.faviconData = Data(repeating: 0, count: desktopFaviconByteLimit)
        try check("favicon")
        page.faviconData?.append(1)
        try check("globe")
        page.icon = "🌐"
        try check("emoji", "🌐")
        page.faviconData = Data([1])
        page.icon = SpaceSymbols.presets[0].symbol
        try check("preset", SpaceSymbols.presets[0].symbol)
        page.folioID = UUID()
        try check("folio")
    }

    func testCountAndIconRevisionsAreIndependentAndRetireTogether() throws {
        let model = try workspace()
        let owner = try owner(model)
        let profile = model.spaces[0].profileID
        let page = model.spaces[0].tabs[0]
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let token = try XCTUnwrap(binding.present(state)?.token)
        var source = Source(state: state, admitted: true, host: .windows)
        func icon(_ revision: UInt64) -> DesktopSidebarIcon? {
            binding.essentialIcon(source, presentation: token, tab: page.id, profile: profile, revision: revision)
        }
        XCTAssertNil(icon(0))
        XCTAssertNil(
            binding.essentialIcon(
                source, presentation: token, tab: model.spaces[0].tabs[1].id, profile: profile, revision: 1))
        let initial = try XCTUnwrap(icon(1))
        XCTAssertEqual(initial.image, page.faviconData)
        let frame = try metadata(initial)
        XCTAssertEqual(frame.string("label"), "Essential Mail")
        XCTAssertEqual(frame.string("help"), "")
        XCTAssertNotNil(binding.essentialCounts(source, presentation: token, revision: 10))
        XCTAssertNil(icon(1))
        XCTAssertNotNil(icon(2))
        XCTAssertNil(binding.essentialIcon(source, presentation: token, tab: page.id, profile: UUID(), revision: 3))
        XCTAssertNil(icon(3))
        source.admitted = false
        XCTAssertNil(icon(4))
        source.admitted = true
        XCTAssertNil(icon(4))
        let next = try XCTUnwrap(binding.present(state)?.token)
        XCTAssertNil(icon(5))
        try owner.mutate { $0.spaces[0].tabs[0].icon = "🌐" }
        XCTAssertNil(binding.essentialIcon(source, presentation: next, tab: page.id, profile: profile, revision: 1))
        let current = try XCTUnwrap(binding.present(state)?.token)
        let updated = try XCTUnwrap(
            binding.essentialIcon(source, presentation: current, tab: page.id, profile: profile, revision: 1))
        XCTAssertTrue(updated.image.isEmpty)
        XCTAssertEqual(try metadata(updated).string("kind"), "emoji")
        binding.retire()
        XCTAssertNil(binding.essentialIcon(source, presentation: current, tab: page.id, profile: profile, revision: 2))
    }

    func testRowSlotsKeepRevisionsAndBoundCombinedBytes() {
        var budget = DesktopRowIconBudget()
        let tabs = (0...256).map { _ in UUID() }
        for tab in tabs.prefix(256) { XCTAssertTrue(budget.issue(tab, revision: 1)) }
        XCTAssertFalse(budget.issue(tabs[256], revision: 1))
        for tab in tabs.prefix(8) { XCTAssertTrue(budget.reserve(tab, revision: 1, bytes: desktopFaviconByteLimit)) }
        XCTAssertFalse(budget.reserve(tabs[8], revision: 1, bytes: 1))
        XCTAssertTrue(budget.issue(tabs[0], revision: 2))
        XCTAssertFalse(budget.reserve(tabs[0], revision: 1, bytes: 1))
        XCTAssertTrue(budget.reserve(tabs[8], revision: 1, bytes: 1))
        XCTAssertFalse(budget.issue(tabs[0], revision: 2))
    }

    func testRowsRequireVisibleRoleAndCurrentProfile() throws {
        var model = try workspace()
        let tile = model.spaces[0].tabs[0]
        let regular = model.spaces[0].tabs[1]
        var folder = AvenFolder(name: "Folder")
        folder.collapsed = true
        var pin = AvenTab(url: tile.url, title: "Private title", pinned: true)
        pin.folderID = folder.id
        pin.faviconData = Data([4, 5])
        model.spaces[0].folders = [folder]
        model.spaces[0].tabs.insert(pin, at: 1)
        let owner = try owner(model)
        let profile = model.spaces[0].profileID
        var state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        var token = try XCTUnwrap(binding.present(state)?.token)
        var source = Source(state: state, admitted: true, host: .windows)
        func request(_ page: AvenTab, _ role: DesktopSidebarIcon.Role, _ revision: UInt64 = 1) -> DesktopSidebarIcon? {
            binding.rowIcon(source, presentation: token, tab: page.id, profile: profile, revision: revision, role: role)
        }
        XCTAssertNil(request(pin, .pin))
        XCTAssertNil(request(tile, .pin))
        XCTAssertNil(request(regular, .pin))
        XCTAssertNotNil(request(regular, .regular))
        XCTAssertNil(request(regular, .regular))
        state.loadedTabIDs = [pin.id]
        source = Source(state: state, admitted: true, host: .windows)
        XCTAssertNil(request(pin, .pin))
        token = try XCTUnwrap(binding.present(state)?.token)
        XCTAssertNil(request(pin, .regular))
        XCTAssertNil(binding.essentialIcon(source, presentation: token, tab: pin.id, profile: profile, revision: 1))
        let icon = try XCTUnwrap(request(pin, .pin))
        XCTAssertEqual(icon.image, pin.faviconData)
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: icon.metadata) as? IntegrationData)
        XCTAssertEqual(
            Set(frame.keys),
            ["version", "window", "space", "presentation", "tab", "revision", "style", "role", "kind", "icon"])
        XCTAssertEqual(frame.string("role"), "pin")
        XCTAssertNil(
            binding.rowIcon(source, presentation: token, tab: pin.id, profile: UUID(), revision: 2, role: .pin))
        XCTAssertNil(request(pin, .pin, 2))
        source.admitted = false
        XCTAssertNil(request(pin, .pin, 3))
        source.admitted = true
        XCTAssertNil(request(pin, .pin, 3))
        XCTAssertNotNil(request(pin, .pin, 4))
        try owner.mutate { $0.spaces[0].tabs[1].icon = "🌐" }
        XCTAssertNil(request(pin, .pin, 5))
    }

    // The simulated grant uses the same non-Windows backend as DesktopSidebarIntentTests.
    #if !os(Windows)
        func testLockedSpaceCannotDeliverStoredBytes() throws {
            var model = try workspace()
            model.version = 2
            model.spaces[0].protection = .init(method: .password)
            let owner = try owner(model, protected: true)
            try owner.enableProtection()
            let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
            let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
            let request = try owner.beginSpaceAuthentication(in: nil, space: state.spaceID)
            try owner.finishSpaceAuthentication(in: nil, token: request.token, authenticated: true)
            let token = try XCTUnwrap(binding.present(state)?.token)
            try owner.lockProtectedSpace(state.spaceID)
            let input = Source(state: state, admitted: true, host: .mac)
            XCTAssertNil(
                binding.essentialIcon(
                    input, presentation: token, tab: model.spaces[0].tabs[0].id, profile: model.spaces[0].profileID,
                    revision: 1))
            XCTAssertNil(
                binding.rowIcon(
                    input, presentation: token, tab: model.spaces[0].tabs[1].id, profile: model.spaces[0].profileID,
                    revision: 1, role: .regular))
        }
    #endif
}

#if os(macOS)
    import ImageIO
    import UniformTypeIdentifiers

    extension DesktopEssentialIconTests {
        private func bitmap(_ type: UTType, width: Int = 2, height: Int = 1) throws -> Data {
            let context = try XCTUnwrap(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.clear(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            context.setFillColor(red: 0.1, green: 0.4, blue: 0.8, alpha: 1)
            context.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
            let image = try XCTUnwrap(context.makeImage())
            let output = NSMutableData()
            let destination = try XCTUnwrap(
                CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return output as Data
        }

        private func decodedPNG(_ data: Data) throws -> CGImage {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier)
            return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }

        func testMacSavedFormatsAndBounds() async throws {
            for type in [UTType.png, .jpeg] {
                let bytes = try bitmap(type)
                let result = await DesktopMacFavicon.prepare(bytes)
                XCTAssertEqual(result, bytes)
            }
            let tooWide = try bitmap(.tiff, width: 4097)
            let tooLarge = Data(repeating: 0, count: desktopFaviconByteLimit + 1)
            for bytes in [Data(), Data([0x49, 0x49, 42, 0]), tooWide, tooLarge] {
                let result = await DesktopMacFavicon.prepare(bytes)
                XCTAssertNil(result)
            }
            let scaled = await DesktopMacFavicon.prepare(try bitmap(.tiff, width: 512, height: 2))
            let image = try decodedPNG(XCTUnwrap(scaled))
            XCTAssertLessThanOrEqual(image.width, 256)
            XCTAssertEqual(image.height, 1)
        }

        @MainActor
        func testFailedMacRowReleasesOnlyItsOwnProvisionalBytes() async throws {
            var model = try workspace()
            let page = model.spaces[0].tabs[1]
            model.spaces[0].tabs[1].faviconData = try bitmap(.png)
            let full = Data(repeating: 1, count: desktopFaviconByteLimit)
            let rows = (0..<8).map { i in
                var row = AvenTab(url: page.url, title: "Row \(i)")
                row.faviconData = full
                return row
            }
            model.spaces[0].tabs.append(contentsOf: rows)
            let owner = try owner(model)
            let profile = model.spaces[0].profileID
            let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
            let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
            let source = Source(state: state, admitted: true, host: .mac)
            enum Outcome { case denied, missing, newerRevision, newPresentation }
            for outcome in [Outcome.denied, .missing, .newerRevision, .newPresentation] {
                var token = try XCTUnwrap(binding.present(state)?.token)
                func reserve(_ id: UUID, _ revision: UInt64 = 1) -> Bool {
                    binding.rowIcon(
                        source, presentation: token, tab: id, profile: profile, revision: revision, role: .regular)?
                        .image.isEmpty == false
                }
                var checks = 0
                let result = await binding.macSidebarIcon(
                    presentation: token, tab: page.id, profile: profile, revision: 1, role: .regular
                ) {
                    checks += 1
                    guard checks == 2 else { return source }
                    switch outcome {
                    case .denied: return Source(state: state, admitted: false, host: .mac)
                    case .missing: return nil
                    case .newerRevision: XCTAssertTrue(reserve(page.id, 2))
                    case .newPresentation:
                        guard let next = binding.present(state) else { XCTFail("Missing replacement"); return nil }
                        token = next.token
                        XCTAssertTrue(reserve(page.id))
                    }
                    return source
                }
                XCTAssertEqual(checks, 2)
                XCTAssertNil(result)
                XCTAssertFalse(reserve(page.id))
                for row in rows.prefix(7) { XCTAssertTrue(reserve(row.id)) }
                // The eighth full row fits only if no newer grant holds the PNG.
                XCTAssertEqual(reserve(rows[7].id), outcome == .denied || outcome == .missing)
            }
        }

        @MainActor
        func testRegularMacTIFFRechecksAdmissionAfterPreparing() async throws {
            var model = try workspace()
            model.spaces[0].tabs[1].faviconData = try bitmap(.tiff)
            let owner = try owner(model)
            let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
            let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
            let token = try XCTUnwrap(binding.present(state)?.token)
            for revision in UInt64(1)...2 {
                var checks = 0
                let result = await binding.macSidebarIcon(
                    presentation: token, tab: model.spaces[0].tabs[1].id, profile: model.spaces[0].profileID,
                    revision: revision, role: .regular
                ) {
                    checks += 1
                    return Source(state: state, admitted: revision == 1 || checks == 1, host: .mac)
                }
                XCTAssertEqual(checks, 2)
                if revision == 1 {
                    XCTAssertEqual(try decodedPNG(XCTUnwrap(result?.image)).width, 2)
                } else {
                    XCTAssertNil(result)
                }
            }
        }

        @MainActor
        func testMacIconCancellationDuringEitherSourceObservation() async throws {
            for cancelAt in [1, 2] {
                var model = try workspace()
                model.spaces[0].tabs[0].faviconData = cancelAt == 1 ? nil : try bitmap(.tiff)
                let owner = try owner(model)
                let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
                let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
                let token = try XCTUnwrap(binding.present(state)?.token)
                let tab = model.spaces[0].tabs[0].id
                let profile = model.spaces[0].profileID
                let result = await Task { @MainActor in
                    var observations = 0
                    let icon = await binding.macSidebarIcon(
                        presentation: token, tab: tab, profile: profile, revision: 1
                    ) {
                        observations += 1
                        if observations == cancelAt { withUnsafeCurrentTask { $0?.cancel() } }
                        return Source(state: state, admitted: true, host: .mac)
                    }
                    return (observations, icon == nil)
                }.value
                XCTAssertEqual(result.0, cancelAt)
                XCTAssertTrue(result.1)
            }
        }

        @MainActor
        func testMacSavedTIFFPreservesTransparencyAndRejectsLateDelivery() async throws {
            var model = try workspace()
            let original = try bitmap(.tiff)
            model.spaces[0].tabs[0].faviconData = original
            let owner = try owner(model)
            let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID)
            let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
            let token = try XCTUnwrap(binding.present(state)?.token)
            let source = Source(state: state, admitted: true, host: .mac)
            let tab = model.spaces[0].tabs[0].id
            let profile = model.spaces[0].profileID
            let first = await binding.macSidebarIcon(presentation: token, tab: tab, profile: profile, revision: 1) {
                source
            }
            let icon = try XCTUnwrap(first)
            XCTAssertEqual(try metadata(icon).string("kind"), "favicon")
            let image = try decodedPNG(icon.image)
            XCTAssertEqual(image.width, 2)
            XCTAssertEqual(image.height, 1)
            let alpha = try XCTUnwrap(
                CGContext(
                    data: nil, width: 2, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            alpha.setBlendMode(.copy)
            alpha.draw(image, in: CGRect(x: 0, y: 0, width: 2, height: 1))
            let samples = try XCTUnwrap(alpha.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertEqual(samples[3], 0)
            XCTAssertEqual(samples[7], 255)
            XCTAssertEqual(owner.snapshot?.spaces[0].tabs[0].faviconData, original)

            // Replace authority between decoding and delivery without relying on task timing.
            for replacePresentation in [false, true] {
                var checks = 0
                let late = await binding.macSidebarIcon(
                    presentation: token, tab: tab, profile: profile,
                    revision: replacePresentation ? 4 : 2
                ) {
                    checks += 1
                    if checks == 2 {
                        if replacePresentation {
                            XCTAssertNotNil(binding.present(state))
                        } else {
                            XCTAssertNotNil(
                                binding.essentialIcon(
                                    source, presentation: token, tab: tab, profile: profile, revision: 3))
                        }
                    }
                    return source
                }
                XCTAssertEqual(checks, 2)
                XCTAssertNil(late)
            }
        }
    }
#endif

#if os(macOS)
    extension DesktopEssentialIconTests {
        @MainActor
        func testWindowByteLimitSkipsNewRowsAndReplacesPriorImageWithGlobe() async throws {
            let fixture = try ToolbarFixture()
            let url = try XCTUnwrap(URL(string: "https://example.test/"))
            var tile = AvenTab(url: url, title: "Essential", pinned: true)
            tile.essential = true
            var converted = AvenTab(url: url)
            let original = try bitmap(.tiff, width: 128, height: 128)
            converted.faviconData = original
            let prepared = await DesktopMacFavicon.prepare(original)
            let size = try XCTUnwrap(prepared?.count)
            XCTAssertLessThan(size, original.count)
            // Fill the remaining budget after the first TIFF shrinks to PNG.
            let rows = (0..<9).map { index in
                var row = AvenTab(url: url)
                let limit = desktopFaviconByteLimit
                row.faviconData = Data(repeating: 1, count: index == 7 ? limit - size : limit)
                return row
            }
            try fixture.owner.mutate {
                $0.spaces[0].tabs.insert(tile, at: 0)
                $0.spaces[0].tabs.append(converted)
                $0.spaces[0].tabs.append(contentsOf: rows)
            }
            let model = try XCTUnwrap(fixture.owner.snapshot)
            let state = DesktopSidebarState(windowID: fixture.window, spaceID: model.selectedSpaceID)
            let root = DesktopWindowTransfer(owner: fixture.owner, window: fixture.window) { fixture.selection }
            let details = DesktopWindowTransfer.SidebarDetails(
                window: fixture.window, space: state.spaceID, host: .mac,
                revokeArtwork: { _, _ in XCTFail("Capacity revoked the window") }, admitted: { true })
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil, headingIcon: "\u{E001}", sidebarDetails: details) { _ in true }
            )
            let grant = try XCTUnwrap(root.artwork)
            let source = Source(state: state, admitted: true, host: .mac)
            func request(_ page: AvenTab, revision: UInt64 = 1) -> DesktopWindowTransfer.ArtworkRequest {
                .init(
                    tab: page.id, profile: model.spaces[0].profileID, role: page.isEssential ? nil : .regular,
                    revision: revision)
            }
            XCTAssertTrue(root.deliverArtwork(grant, request: request(tile), current: { source }) { _ in true })
            let first = await root.deliverMacArtwork(grant, request: request(converted), current: { source }) {
                $0.image.count == size
            }
            XCTAssertTrue(first)
            for row in rows.prefix(8) {
                XCTAssertTrue(
                    root.deliverArtwork(grant, request: request(row), current: { source }) {
                        $0.image.count == row.faviconData?.count
                    })
            }
            XCTAssertFalse(
                root.deliverArtwork(grant, request: request(rows[8]), current: { source }) { _ in
                    XCTFail("New over-budget row reached the host")
                    return false
                })
            var fallback: DesktopSidebarIcon?
            let replaced = await root.deliverMacArtwork(
                grant, request: request(converted, revision: 2), current: { source }
            ) {
                fallback = $0
                return true
            }
            XCTAssertTrue(replaced)
            let icon = try XCTUnwrap(fallback)
            XCTAssertTrue(icon.image.isEmpty)
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: icon.metadata) as? IntegrationData)
            XCTAssertEqual(frame.string("kind"), "globe")
            XCTAssertEqual(frame["revision"] as? UInt64, 2)
            XCTAssertTrue(
                root.deliverArtwork(grant, request: request(tile, revision: 2), current: { source }) { _ in true })
        }
    }
#endif
