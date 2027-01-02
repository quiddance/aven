import AppKit
import CoreText
import SwiftUI
#if REFERENCE || PRESETS || EMPTY_DOWNLOADS || FOOTER
    import AvenCore
    import AvenKit
#endif
#if REFERENCE
    #if !NEW_TAB
        @testable import AvenUI
    #endif
#else
    import EidosHost

    private struct MountedProfiles: NSViewRepresentable {
        let host: EidosHost

        func makeNSView(context: Context) -> NSView { host.root }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }
#endif

@main @MainActor
private enum ProfileCapture {
    static func main() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        let args = CommandLine.arguments
        guard sysctlbyname("hw.model", &model, &size, nil, 0) == 0,
            String(cString: model).hasPrefix("VirtualMac"), Locale.current.identifier(.bcp47) == "en-US",
            (args.count == 3 && args[1] == "--guest-required")
                || (args.count == 4 && args[1] == "--guest-capture"
                    && args[3].range(of: #"\A[a-zA-Z0-9][a-zA-Z0-9._+-]*\z"#, options: .regularExpression) != nil
                    && args[3].lowercased() != "unknown")
        else { exit(2) }
        let app = NSApplication.shared
        let dest = URL(fileURLWithPath: args[2])
        if args[1] == "--guest-required" {
            do { try Frame.requirements(to: dest) } catch { exit(1) }
            return
        }
        guard app.setActivationPolicy(.regular) else { exit(1) }
        Task {
            do {
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
                try await collect(dest, run: args[3])
                exit(0)
            } catch {
                let reason = (error as? Issue).map { String(describing: $0) } ?? "I/O"
                FileHandle.standardError.write(Data("Profile capture failed: \(reason)\n".utf8))
                exit(1)
            }
        }
        app.run()
    }

    private static func collect(_ dest: URL, run: String) async throws {
        guard let exe = Bundle.main.executableURL else { throw Issue.resources }
        let build = sha256(try Data(contentsOf: exe, options: .mappedIfSafe))
        #if EMPTY_DOWNLOADS
            for key in [
                "play.fill", "pause.fill", "magnifyingglass", "line.3.horizontal.decrease.circle", "arrow.down.circle",
            ] {
                guard AvenIconCatalog.commands(for: key, bold: key == "arrow.down.circle")?.isEmpty == false
                else { throw Issue.resources }
            }
        #endif
        #if PRESETS || (FOOTER && !REFERENCE)
            let presets = SpaceSymbols.presets
            guard presets.count == 84, presets[0].symbol == "circle.fill",
                presets[32].symbol == "person.crop.circle.fill",
                Set(presets.map(\.symbol)).count == presets.count,
                presets.allSatisfy({ AvenIconCatalog.commands(for: $0.symbol)?.isEmpty == false })
            else { throw Issue.resources }
            #if FOOTER
                guard !presets.contains(where: { $0.symbol == "plus" }),
                    AvenIconCatalog.commands(for: "books.vertical")?.isEmpty == false,
                    AvenIconCatalog.commands(for: "plus")?.isEmpty == false
                else { throw Issue.resources }
            #endif
        #elseif REFERENCE && FOOTER
            for key in ["briefcase.fill", "house.fill", "books.vertical", "plus"] {
                guard AvenIconCatalog.commands(for: key)?.isEmpty == false else { throw Issue.resources }
            }
        #elseif REFERENCE && REGULAR_TAB
            guard AvenIconCatalog.commands(for: "globe")?.isEmpty == false else { throw Issue.resources }
        #elseif REFERENCE && NEW_TAB
            guard AvenIconCatalog.commands(for: "plus")?.isEmpty == false else { throw Issue.resources }
        #elseif REFERENCE && !EMPTY_DOWNLOADS
            guard AvenIconCatalog.commands(for: "person.crop.circle.fill") != nil else { throw Issue.resources }
        #endif
        #if !REFERENCE && !PRESETS
            let folder = exe.deletingLastPathComponent()
            let font = folder.appendingPathComponent("AvenIcons.ttf") as CFURL
            guard FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("LICENSE").path),
                CTFontManagerRegisterFontsForURL(font, .process, nil)
            else { throw Issue.resources }
            defer { CTFontManagerUnregisterFontsForURL(font, .process, nil) }
        #endif
        var manifest = [[String: Any]]()
        for frame in Frame.plan {
            print("Capturing \(frame.id)")
            let row = try await measure(frame, dest: dest)
            if frame.index == 1, let previous = manifest.last {
                guard previous["sha256"] as? String != row["sha256"] as? String else { throw Issue.image }
            }
            #if FOOTER
                guard manifest.suffix(frame.index).allSatisfy({ $0["sha256"] as? String != row["sha256"] as? String })
                else { throw Issue.image }
            #elseif REGULAR_TAB
                if frame.index == 2 {
                    guard manifest.suffix(2).allSatisfy({ $0["sha256"] as? String != row["sha256"] as? String })
                    else { throw Issue.image }
                }
            #endif
            manifest.append(row)
        }
        try record(
            ["platform": "macos", "run": run, "revision": sourceRevision, "build": build, "frames": manifest],
            to: dest.appendingPathComponent("manifest.json"))
        #if FOOTER
            print("PASS captured \(manifest.count) synthetic sidebar footer frames")
        #elseif EMPTY_DOWNLOADS
            print("PASS captured \(manifest.count) empty Downloads body frames")
        #elseif LOADING
            print("PASS captured \(manifest.count) synthetic loading frames")
        #elseif REGULAR_TAB
            print("PASS captured \(manifest.count) synthetic regular tab frames")
        #elseif NEW_TAB
            print("PASS captured \(manifest.count) synthetic New Tab frames")
        #elseif PRESETS
            print("PASS captured \(manifest.count) synthetic preset frames")
        #else
            print("PASS captured \(manifest.count) synthetic Profiles frames")
        #endif
    }

    private static func measure(_ frame: Frame, dest: URL) async throws -> [String: Any] {
        guard let appearance = NSAppearance(named: frame.appearance) else { throw Issue.environment }
        NSApp.appearance = appearance
        let scheme: ColorScheme = frame.dark ? .dark : .light
        let size = frame.size
        #if REFERENCE && LOADING
            let content = Color.clear.overlay(alignment: .topTrailing) {
                PageStatusControls(loading: true, progress: frame.progress, load: nil) { EmptyView() }
            }
        #elseif REFERENCE && NEW_TAB
            let content = ReferenceNewTab()
        #elseif REFERENCE && PRESETS
            let content = ReferencePresets(symbol: .constant(SpaceSymbols.presets[frame.preset].symbol))
        #elseif REFERENCE
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            let clipboard = NSPasteboard.withUniqueName()
            defer { clipboard.releaseGlobally() }
            #if FOOTER
                var sample = Workspace()
                let profile = sample.profiles[0].id
                sample.spaces = [
                    AvenSpace(name: "Work", symbol: "briefcase.fill", profileID: profile),
                    AvenSpace(name: "Home", symbol: "house.fill", profileID: profile),
                ]
                sample.selectedSpaceID = sample.spaces[frame.index & 1].id
                sample.sidebarPosition = frame.right ? .right : .left
            #elseif EMPTY_DOWNLOADS
                var sample = Workspace()
                sample.profiles[0].name = "Work"
            #elseif REGULAR_TAB
                guard let url = URL(string: "https://example.test/") else { throw Issue.row("fixture URL") }
                var tab = AvenTab(url: url, title: "Example")
                var other = AvenTab(url: url, title: "Other")
                // AvenStore fills missing visit dates during startup. Seed both before snapshot comparison.
                let visit = Date()
                tab.lastVisitedAt = visit
                other.lastVisitedAt = visit
                var sample = Workspace()
                sample.spaces[0].tabs = [tab, other]
                sample.spaces[0].selectedTabID = frame.index == 1 ? tab.id : other.id
            #else
                let work = AvenProfile(name: "Work")
                let personal = AvenProfile(name: "Personal")
                var sample = Workspace()
                sample.profiles = [work, personal]
                sample.spaces = [
                    AvenSpace(name: "One", profileID: work.id), AvenSpace(name: "Two", profileID: work.id),
                ]
                sample.selectedSpaceID = sample.spaces[0].id
            #endif
            let store = AvenStore(
                engine: nil, stateURL: dir.appendingPathComponent("workspace.json"), pasteboard: clipboard,
                mirror: sample, monitorDownloadFiles: false)
            defer { store.shutdown() }
            #if FOOTER
                func verifyStore() throws {
                    let spaces = store.presentationWorkspace.spaces
                    guard store.hasSpaceSidebar, store.pages.isEmpty, store.librarySection == nil,
                        store.space.id == sample.selectedSpaceID, store.sidebarPosition == sample.sidebarPosition,
                        spaces.map(\.id) == sample.spaces.map(\.id),
                        spaces.map(\.name) == ["Work", "Home"],
                        spaces.map(\.symbol) == ["briefcase.fill", "house.fill"],
                        spaces.allSatisfy({ $0.protection == nil && $0.tabs.isEmpty }),
                        store.downloads.active.isEmpty, store.downloads.items.isEmpty, store.downloads.failure == nil
                    else { throw Issue.row("\(frame.id) unexpected regular footer state") }
                }
                try verifyStore()
                let content = ReferenceFooter(store: store)
            #elseif EMPTY_DOWNLOADS
                func verifyStore() throws {
                    let downloads = store.downloads
                    guard store.pages.isEmpty, store.presentationWorkspace.profiles == sample.profiles,
                        downloads.filter == AvenCore.DownloadFilter(), downloads.failure == nil,
                        downloads.items.isEmpty,
                        !downloads.hasMore, downloads.active.isEmpty, downloads.selection == nil,
                        store.mediaLibrary.preview == nil
                    else { throw Issue.row("Unexpected synthetic Downloads state") }
                }
                try verifyStore()
                let content = ReferenceDownloads(store: store)
            #elseif REGULAR_TAB
                if frame.index == 2 { store.selectSidebarTab(tab.id, individual: true) }
                let space = store.space
                let picked = store.tabSelection.ids.contains(tab.id)
                guard space.id == sample.selectedSpaceID else { throw Issue.row("unexpected space") }
                guard space.tabs == [tab, other] else {
                    throw Issue.row(
                        "\(frame.id) tabs=\(space.tabs.count) order=\(space.tabs.map(\.id) == [tab.id, other.id]) "
                            + "example=\(space.tabs.first == tab) other=\(space.tabs.last == other)")
                }
                guard space.selectedTabID == sample.spaces[0].selectedTabID, picked == (frame.index == 2) else {
                    throw Issue.row(
                        "\(frame.id) active=\(space.selectedTabID == tab.id) other=\(space.selectedTabID == other.id) "
                            + "picked=\(picked)")
                }
                guard store.tabForDisplay(tab) == tab else { throw Issue.row("display snapshot changed") }
                guard store.pages.isEmpty else { throw Issue.row("unexpected live page") }
                guard tab.faviconData == nil, tab.icon == nil, tab.folioID == nil else {
                    throw Issue.row("unexpected favicon, icon or Folio")
                }
                let content = referenceRegularTab(tab, store: store)
            #else
                let selected = sample.profiles[frame.index].id
                let model = store.presentationWorkspace
                guard model.profiles == sample.profiles,
                    model.settingsProfile(selected, fallback: store.space.profileID) == selected,
                    model.spaces.filter({ $0.profileID == selected }).count == (frame.index == 0 ? 2 : 0)
                else { throw Issue.state }
                let content = ReferenceProfiles(store: store, selected: selected)
                    .tint(
                        Color.spaceAccent(
                            gradient: store.space.theme?.gradient, tint: store.space.themeColor, scheme: scheme)
                    )
                    .buttonStyle(.bordered)
            #endif
        #else
            let registry = EidosNativeRegistry()
            #if PRESETS || FOOTER
                for preset in SpaceSymbols.presets {
                    registry.registerTemplateImage(preset.symbol, image: AvenIcon.image(preset.symbol, size: 16))
                    guard registry.hasTemplateImage(preset.symbol) else { throw Issue.resources }
                }
            #endif
            #if EMPTY_DOWNLOADS
                for (key, size) in [
                    ("play.fill", 16), ("pause.fill", 16), ("line.3.horizontal.decrease.circle", 16),
                    ("arrow.down.circle", 48),
                ] {
                    let image = AvenIcon.image(key, size: CGFloat(size), bold: key == "arrow.down.circle")
                    registry.registerTemplateImage(key, image: image)
                    guard registry.hasTemplateImage(key) else { throw Issue.resources }
                }
                let pointer = Data("AAAAAAAA-BBBB-CCCC-DDDD-000000000001".utf8).withUnsafeBytes { buffer in
                    aven_download_empty_probe_create(
                        EidosBytes(data: buffer.bindMemory(to: UInt8.self).baseAddress, len: buffer.count), 1)
                }
            #elseif LOADING
                var surface: NSColor?
                appearance.performAsCurrentDrawingAppearance {
                    surface = NSColor.windowBackgroundColor.usingColorSpace(.sRGB)
                }
                guard let surface, surface.alphaComponent == 1 else { throw Issue.environment }
                let rgba = [
                    surface.redComponent, surface.greenComponent, surface.blueComponent, surface.alphaComponent,
                ]
                .reduce(UInt32(0)) { ($0 << 8) | UInt32((min(1, max(0, $1)) * 255).rounded()) }
                let pointer = aven_loading_capture_create(frame.dark ? 1 : 0, UInt32(frame.index), rgba)
            #elseif FOOTER
                registry.registerTemplateImage("plus", image: AvenIcon.image("plus", size: 15))
                registry.registerTemplateImage(
                    "footer.books.vertical", image: AvenIcon.image("books.vertical", size: 20)
                )
                guard registry.hasTemplateImage("plus"), registry.hasTemplateImage("footer.books.vertical") else {
                    throw Issue.resources
                }
                let primary = try rgba(.labelColor, appearance)
                let secondary = try rgba(.secondaryLabelColor, appearance)
                let pointer = aven_footer_capture_create_with_tints(UInt32(frame.index), primary, secondary)
            #elseif REGULAR_TAB
                let pointer = aven_regular_tab_capture_create(1, Float(size.width), UInt32(frame.index))
            #elseif NEW_TAB
                let pointer = aven_new_tab_capture_create(1, Float(size.width))
            #elseif PRESETS
                let pointer = aven_preset_capture_create(1, UInt32(size.width), UInt32(size.height))
            #else
                let pointer = aven_profile_capture_create(1, UInt32(size.width), UInt32(size.height))
            #endif
            guard let pointer else { throw Issue.resources }
            let host = EidosHost(application: pointer, registry: registry)
            defer { precondition(host.close() == nil) }
            host.onIntent = { _ in preconditionFailure("Unexpected Profiles action") }
            host.lifecycle(0)
            host.resize(size)
            #if EMPTY_DOWNLOADS
                guard host.updateSnapshot(Data("empty".utf8)) else { throw Issue.state }
            #elseif !NEW_TAB && !REGULAR_TAB && !LOADING && !FOOTER
                guard host.updateSnapshot(Data(String(frame.index).utf8)) else { throw Issue.state }
            #endif
            let content = MountedProfiles(host: host)
        #endif
        #if LOADING
            let gray = Double(frame.paneGray) / 255
            let background = Color(.sRGB, red: gray, green: gray, blue: gray, opacity: 1)
        #else
            let background = Color(nsColor: .windowBackgroundColor)
        #endif
        let root = NSHostingView(
            rootView: content.frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(background).environment(\.colorScheme, scheme))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = root
        defer { window.close() }
        window.center()
        #if EMPTY_DOWNLOADS
            // Place the entire panel away from the pointer without moving it.
            guard let screen = window.screen else { throw Issue.environment }
            let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            let frameSize = window.frame.size
            let origins = [
                window.frame.origin,
                NSPoint(x: area.minX, y: area.minY),
                NSPoint(x: area.maxX - frameSize.width, y: area.maxY - frameSize.height),
            ]
            guard
                let origin = origins.first(where: {
                    let rect = NSRect(origin: $0, size: frameSize)
                    return area.contains(rect) && !rect.insetBy(dx: -16, dy: -16).contains(NSEvent.mouseLocation)
                })
            else { throw Issue.environment }
            window.setFrameOrigin(origin)
        #elseif NEW_TAB || REGULAR_TAB || LOADING || FOOTER
            // Keep both native controls at rest without moving the guest pointer.
            if window.frame.insetBy(dx: -16, dy: -16).contains(NSEvent.mouseLocation) {
                #if LOADING
                    window.setFrameOrigin(
                        NSPoint(x: window.frame.minX, y: window.frame.minY + window.frame.height + 20))
                #else
                    window.setFrameOrigin(NSPoint(x: window.frame.minX, y: window.frame.minY + 120))
                #endif
            }
        #endif
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let deadline = ContinuousClock.now + .seconds(5)
        while !window.isKeyWindow || !NSApp.isActive {
            guard ContinuousClock.now < deadline else { throw Issue.activation }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard window.makeFirstResponder(nil) else { throw Issue.activation }
        root.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        root.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        #if !REFERENCE
            guard host.root.window === window, host.root.bounds.size == size else {
                throw Issue.row(
                    "\(frame.id) attached=\(host.root.window === window) bounds=\(host.root.bounds) expected=\(size)")
            }
        #endif
        #if REFERENCE && (EMPTY_DOWNLOADS || FOOTER)
            try verifyStore()
        #endif
        let result = try frame.capture(root, window: window, dest: dest)
        #if REFERENCE && (EMPTY_DOWNLOADS || FOOTER)
            try verifyStore()
        #elseif FOOTER
            try verifyTemplates(host.root, frame, appearance, primary, secondary)
        #elseif EMPTY_DOWNLOADS
            guard host.updateSnapshot(Data()) else { throw Issue.state }
        #endif
        return result
    }

    #if FOOTER && !REFERENCE
        private static func rgba(_ color: NSColor, _ appearance: NSAppearance) throws -> UInt32 {
            var resolved: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB)
            }
            guard let resolved else { throw Issue.environment }
            return [resolved.redComponent, resolved.greenComponent, resolved.blueComponent, resolved.alphaComponent]
                .reduce(UInt32(0)) { ($0 << 8) | UInt32((min(1, max(0, $1)) * 255).rounded()) }
        }

        private static func verifyTemplates(
            _ root: NSView, _ frame: Frame, _ appearance: NSAppearance, _ primary: UInt32, _ secondary: UInt32
        ) throws {
            func descendants<T: NSView>(_ parent: NSView, _ type: T.Type) -> [T] {
                parent.subviews.flatMap { child -> [T] in
                    if let match = child as? T { return [match] }
                    return descendants(child, type)
                }
            }
            let buttons = descendants(root, NSButton.self)
            let work = frame.index & 1 == 0
            let expected: [(String, String, CGFloat, UInt32)] = [
                ("Space Work", "briefcase.fill", 16, work ? primary : secondary),
                ("Space Home", "house.fill", 16, work ? secondary : primary),
                ("Create New", "plus", 15, primary),
                ("View Library", "books.vertical", 20, secondary),
            ]
            for (label, symbol, size, tint) in expected {
                guard let button = buttons.first(where: { $0.accessibilityLabel() == label }),
                    descendants(button, NSTextField.self).isEmpty
                else { throw Issue.row("\(frame.id) expected template button for \(label)") }
                let images = descendants(button, NSImageView.self)
                guard images.count == 1, let view = images.first,
                    !view.isHiddenOrHasHiddenAncestor, !view.isAccessibilityElement(),
                    view.bounds.size == NSSize(width: size, height: size), view.visibleRect.contains(view.bounds),
                    let image = view.image, image.isTemplate, image.size == view.bounds.size,
                    let original = AvenIcon.image(symbol, size: size).tiffRepresentation,
                    image.tiffRepresentation == original
                else { throw Issue.row("\(frame.id) unexpected template for \(label)") }
                guard let color = view.contentTintColor, try rgba(color, appearance) == tint else {
                    throw Issue.row("\(frame.id) unexpected tint for \(label)")
                }
            }
        }
    #endif
}
