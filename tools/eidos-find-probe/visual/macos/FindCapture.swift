import AppKit
import CoreText
import SwiftUI
#if REFERENCE
    import AvenKit
    @testable import AvenUI
#else
    import EidosHost
    @_silgen_name("aven_find_presented_create") private func makePresentation() -> OpaquePointer?

    // The host owns sizing, following FolioEidosSurface. The Rust view owns the controls.
    private struct Embedded: NSViewRepresentable {
        let host: EidosHost
        func makeNSView(context: Context) -> Container { Container(host: host) }
        func updateNSView(_ nsView: Container, context: Context) {}
        final class Container: NSView {
            let host: EidosHost
            private var lastSize = CGSize.zero

            init(host: EidosHost) {
                self.host = host
                super.init(frame: .zero)
                addSubview(host.root)
                #if !AVEN_FIND_COMPOSITION
                    host.lifecycle(0)
                #endif
            }

            required init?(coder: NSCoder) { nil }

            override func layout() {
                super.layout()
                guard bounds.size != lastSize, bounds.width > 0, bounds.height > 0 else { return }
                lastSize = bounds.size
                host.root.frame = bounds
                host.resize(bounds.size)
            }
        }
    }
    #if AVEN_FIND_HORIZONTAL_OVERFLOW
        private final class PanelSize: ObservableObject {
            @Published var width: CGFloat
            init(width: CGFloat) { self.width = width }
        }
    #endif

    #if AVEN_FIND_ORDER
        private enum InkMode: String {
            case ink
            case iconFirst = "icon-first"
            case fieldFirst = "field-first"
            case stackCount = "stack-count"
            case stackField = "stack-field"
        }
    #endif

    // Ordinary-page chrome from PageFindBar, without split or reader controls.
    private struct MountedBar: View {
        let host: EidosHost
        static let edgeInset: CGFloat = 12
        static let height: CGFloat = 40
        #if AVEN_FIND_HORIZONTAL_OVERFLOW
            @ObservedObject var panel: PanelSize
            #if AVEN_FIND_PROJECTED
                let layers: EidosTemplateLayers
                let field: EidosProjectedInput

                private var surface: some View {
                    ZStack {
                        EidosTemplateOverlay(layers: layers, partition: .only("find.magnifier"))
                        field.zIndex(1)
                        Embedded(host: host).frame(width: panel.width).zIndex(2)
                        EidosTemplateOverlay(layers: layers, partition: .excluding("find.magnifier")).zIndex(3)
                    }
                    .frame(width: panel.width, height: Self.height)
                }
            #elseif EIDOS_COMPOSITION_PROBE
                let probe: EidosTemplateProbe
                let separate: Bool
                #if AVEN_FIND_COMPOSITION
                    let isolated: EidosIsolatedInput?
                    #if AVEN_FIND_ORDER
                        var inkMode: InkMode?
                    #endif
                #endif
                @ViewBuilder private var surface: some View {
                    let embedded = Embedded(host: host).frame(width: panel.width)
                    if separate {
                        #if AVEN_FIND_ORDER
                            let iconID = "find.magnifier"
                            switch inkMode {
                            case .iconFirst:
                                embedded
                                    .overlay { EidosTemplateOverlay(probe: probe, partition: .only(iconID)) }
                                    .overlay { isolated }
                                    .overlay { EidosTemplateOverlay(probe: probe, partition: .excluding(iconID)) }
                            case .fieldFirst:
                                embedded
                                    .overlay { isolated }
                                    .overlay { EidosTemplateOverlay(probe: probe, partition: .only(iconID)) }
                                    .overlay { EidosTemplateOverlay(probe: probe, partition: .excluding(iconID)) }
                            case .stackCount, .stackField:
                                let fieldFirst = inkMode == .stackField
                                ZStack {
                                    EidosTemplateOverlay(probe: probe, partition: .only(iconID)).zIndex(0)
                                    embedded.zIndex(fieldFirst ? 2 : 1)
                                    isolated.zIndex(fieldFirst ? 1 : 2)
                                    EidosTemplateOverlay(probe: probe, partition: .excluding(iconID)).zIndex(3)
                                }
                                .frame(width: panel.width, height: Self.height)
                            case .ink, nil:
                                embedded.overlay { isolated }.overlay { EidosTemplateOverlay(probe: probe) }
                            }
                        #elseif AVEN_FIND_COMPOSITION
                            embedded.overlay { isolated }.overlay { EidosTemplateOverlay(probe: probe) }
                        #else
                            embedded.overlay { EidosTemplateOverlay(probe: probe) }
                        #endif
                    } else {
                        embedded
                    }
                }
            #else
                private var surface: some View { Embedded(host: host).frame(width: panel.width) }
            #endif
        #else
            private var surface: some View { Embedded(host: host).frame(maxWidth: 360) }
        #endif
        var body: some View {
            surface.frame(height: Self.height)
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                .padding(.horizontal, Self.edgeInset)
                .padding(.top, Self.edgeInset)
        }
    }
#endif

struct Scene {
    let name: String
    let text: String
    let current: Int
    let total: Int
    var count: String {
        #if AVEN_FIND_STRUCTURED_COUNT
            // Fixed fixture expectations independent of the mounted formatter.
            switch name {
            case "initial", "empty", "cleared": return ""
            case "matching", "unfocused", "selected", "short": return "1 of 2"
            case "absent", "no-match": return "0 of 0"
            case "long": return "123,456,789 of 987,654,321"
            default: preconditionFailure("Missing count fixture")
            }
        #else
            return text.isEmpty ? "" : "\(current) of \(total)"
        #endif
    }
    var selected: Bool { name == "selected" }
    var focused: Bool { name != "unfocused" }
}

@main @MainActor
struct Visual {
    static func main() {
        let args = CommandLine.arguments
        let app = NSApplication.shared
        #if AVEN_FIND_STRUCTURED_COUNT
            guard Locale.current.identifier(.bcp47) == "en-US" else {
                log("Structured Find fixtures require an en-US guest")
                exit(1)
            }
        #endif
        let retained = args.count >= 2 && ["--guest-retained-required", "--guest-retained-capture"].contains(args[1])
        if args.count == 3, ["--guest-required", "--guest-retained-required"].contains(args[1]) {
            do {
                try Frame.requirements(to: URL(fileURLWithPath: args[2]), retained: retained)
                return
            } catch {
                log("Cannot write new requirements file")
                exit(1)
            }
        }
        #if REFERENCE
            if args.count == 3, ["--guest-retained-ax", "--guest-retained-cold-check"].contains(args[1]) {
                start(
                    app, destination: args[2], run: nil, retained: true, cold: args[1] == "--guest-retained-cold-check")
                return
            }
        #else
            #if AVEN_FIND_STRUCTURED_COUNT
                if args.count == 3, args[1] == "--guest-close-check" {
                    start(app, destination: args[2], run: nil, retained: true)
                    return
                }
            #endif
            if args.count == 3, args[1] == "--guest-gap-check" {
                start(app, destination: args[2], run: nil, gap: true)
                return
            }
            if args.count == 3, args[1] == "--guest-button-check" {
                start(app, destination: args[2], run: nil)
                return
            }
        #endif
        guard args.count == 4, ["--guest-capture", "--guest-retained-capture"].contains(args[1]),
            args[3].range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._+-]*$"#, options: .regularExpression) != nil,
            args[3].lowercased() != "unknown"
        else {
            log("Use --guest-required NEW-FILE or --guest-capture NEW-DIRECTORY RUN-ID")
            exit(2)
        }
        start(app, destination: args[2], run: args[3], retained: retained)
    }

    static func start(
        _ app: NSApplication, destination: String, run: String?, retained: Bool = false, cold: Bool = false,
        gap: Bool = false
    ) {
        app.setActivationPolicy(.regular)
        Task {
            do {
                let dest = URL(fileURLWithPath: destination, isDirectory: true)
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
                try await collect(dest, run: run, retained: retained, cold: cold, gap: gap)
                exit(0)
            } catch {
                log("Capture failed: " + ((error as? Issue).map { String(describing: $0) } ?? "I/O"))
                exit(1)
            }
        }
        app.run()
    }

    static func collect(_ dest: URL, run: String?, retained: Bool, cold: Bool, gap: Bool) async throws {
        guard let exe = Bundle.main.executableURL else { throw Issue.resources }
        let build = sha256(try Data(contentsOf: exe, options: .mappedIfSafe))
        #if REFERENCE
            guard AvenIconCatalog.commands(for: "magnifyingglass") != nil else { throw Issue.resources }
        #else
            let folder = exe.deletingLastPathComponent()
            let font = folder.appendingPathComponent("AvenIcons.ttf") as CFURL
            guard FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("LICENSE").path),
                CTFontManagerRegisterFontsForURL(font, .process, nil)
            else { throw Issue.resources }
            defer { CTFontManagerUnregisterFontsForURL(font, .process, nil) }
        #endif
        let sample = "A🔎日本語"
        let cases =
            retained
            ? [
                Scene(name: "initial", text: "", current: 0, total: 0),
                Scene(name: "short", text: "alpha", current: 1, total: 2),
                Scene(name: "long", text: "alpha", current: 123456789, total: 987654321),
                Scene(name: "cleared", text: "", current: 0, total: 0),
                Scene(name: "no-match", text: "absent", current: 0, total: 0),
            ]
            : [
                Scene(name: "empty", text: "", current: 0, total: 0),
                Scene(name: "matching", text: sample, current: 1, total: 2),
                Scene(name: "absent", text: "absent zyx", current: 0, total: 0),
                Scene(name: "unfocused", text: sample, current: 1, total: 2),
                Scene(name: "selected", text: sample, current: 1, total: 2),
            ]
        guard let run else {
            NSApp.appearance = NSAppearance(named: .aqua)
            #if REFERENCE
                if cold {
                    try await checkColdMounts(cases, dest)
                    return
                }
                _ = try await measure(cases, 360, false, dest, checkAX: true)
                print("PASS reference Find accessibility checks")
            #else
                if gap {
                    guard let empty = cases.first, empty.name == "empty" else { throw Issue.state }
                    for dark in [false, true] {
                        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                        for width: CGFloat in [360, 276] {
                            _ = try await measure([empty], width, dark, dest, checkGap: true)
                        }
                    }
                    print("PASS mounted Find gap checks")
                    return
                }
                if retained {
                    guard let last = cases.firstIndex(where: { $0.name == "long" }) else { throw Issue.state }
                    for dark in [false, true] {
                        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                        for width: CGFloat in [360, 276] {
                            _ = try await measure(Array(cases[...last]), width, dark, dest, checkClose: true)
                        }
                    }
                    print("PASS mounted Find Close checks")
                    return
                }
                for scene in cases where scene.name == "empty" || scene.name == "unfocused" {
                    _ = try await measure([scene], 360, false, dest, checkButton: true)
                }
                print("PASS mounted Find Next button checks")
            #endif
            return
        }
        var manifest = [[String: Any]]()
        for dark in [false, true] {
            NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            for width: CGFloat in [360, 276] {
                for sequence in retained ? [cases] : cases.map({ [$0] }) {
                    let frames = try await measure(sequence, width, dark, dest)
                    #if REFERENCE
                        if retained {
                            func digest(_ state: String) throws -> String {
                                guard let row = frames.first(where: { $0["state"] as? String == state }),
                                    let hash = row["sha256"] as? String
                                else { throw Issue.state }
                                return hash
                            }
                            guard try digest("short") != digest("long"), try digest("initial") == digest("cleared")
                            else {
                                log("Reference count update or clearing failed at width \(width), dark=\(dark)")
                                throw Issue.image
                            }
                        }
                    #endif
                    manifest += frames
                }
            }
        }
        try record(
            ["platform": "macos", "run": run, "revision": sourceRevision, "build": build, "frames": manifest],
            to: dest.appendingPathComponent("manifest.json"))
        print("PASS captured \(manifest.count) synthetic native panels")
    }

    #if REFERENCE
        static func checkColdMounts(_ cases: [Scene], _ dest: URL) async throws {
            let retained = dest.appendingPathComponent("retained")
            let cold = dest.appendingPathComponent("cold")
            for folder in [retained, cold] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            }
            var failures = 0
            for dark in [false, true] {
                NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                for width: CGFloat in [360, 276] {
                    let frames = try await measure(cases, width, dark, retained)
                    guard frames.count == cases.count else { throw Issue.state }
                    for (scene, frame) in zip(cases, frames) {
                        let fresh = try await measure([scene], width, dark, cold)
                        guard let id = frame["id"] as? String, fresh.first?["id"] as? String == id,
                            let w = frame["width"] as? Int, let h = frame["height"] as? Int,
                            fresh.first?["width"] as? Int == w, fresh.first?["height"] as? Int == h
                        else { throw Issue.environment }
                        let left = try Data(contentsOf: retained.appendingPathComponent(id + ".raw"))
                        let right = try Data(contentsOf: cold.appendingPathComponent(id + ".raw"))
                        guard left.count == w * h * 4, right.count == left.count else { throw Issue.image }
                        if left == right { continue }
                        failures += 1
                        var count = 0
                        var x0 = w, y0 = h, x1 = 0, y1 = 0
                        for pixel in 0..<(w * h) {
                            let offset = pixel * 4
                            if (0..<4).allSatisfy({ left[offset + $0] == right[offset + $0] }) { continue }
                            count += 1
                            let x = pixel % w, y = pixel / w
                            x0 = min(x0, x)
                            y0 = min(y0, y)
                            x1 = max(x1, x + 1)
                            y1 = max(y1, y + 1)
                        }
                        log("Cold mismatch \(id) pixels=\(count) x=[\(x0),\(x1)) y=[\(y0),\(y1))")
                    }
                }
            }
            guard failures == 0 else {
                log("Cold mismatches: \(failures)")
                throw Issue.image
            }
            print("PASS all reference cold mounts match retained panels")
        }

        static func validateReference(_ window: NSWindow, _ scene: Scene) throws {
            var visited = Set<ObjectIdentifier>()
            var controls = [String: Bool]()
            var matches = [String]()
            func inspect(_ node: AnyObject) throws {
                guard visited.insert(ObjectIdentifier(node)).inserted, let ax = node as? NSAccessibilityProtocol else {
                    return
                }
                let label = ax.accessibilityLabel() ?? ""
                if ["Find Previous", "Find Next", "Close Find"].contains(label) {
                    guard controls.updateValue(ax.isAccessibilityEnabled(), forKey: label) == nil else {
                        throw Issue.state
                    }
                } else if label.hasPrefix("Match ") {
                    matches.append(label)
                }
                for child in NSAccessibility.unignoredChildren(from: ax.accessibilityChildren() ?? []) {
                    try inspect(child as AnyObject)
                }
            }
            guard let root = window.contentView else { throw Issue.state }
            try inspect(root)
            let enabled = !scene.text.isEmpty
            guard controls == ["Find Previous": enabled, "Find Next": enabled, "Close Find": true],
                matches == (enabled ? ["Match " + scene.count] : [])
            else {
                print("reference controls", scene.name, controls, matches)
                throw Issue.state
            }
        }
    #endif

    static func measure(
        _ scenes: [Scene], _ width: CGFloat, _ dark: Bool, _ dest: URL, checkButton: Bool = false,
        checkAX: Bool = false, checkClose: Bool = false, checkGap: Bool = false
    )
        async throws -> [[String: Any]]
    {
        guard let scene = scenes.first else { throw Issue.state }
        let retained = scenes.count > 1
        let theme = dark ? "dark" : "light"
        let filename = "\(theme)-\(Int(width))-\(scene.name)"
        FileHandle.standardError.write(Data("Capturing \(filename)\n".utf8))
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = CGSize(width: width, height: 40)
        #if REFERENCE
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: dir) }
            let clipboard = NSPasteboard.withUniqueName()
            defer { clipboard.releaseGlobally() }
            let store = AvenStore(
                engine: nil, stateURL: dir.appendingPathComponent("workspace.json"),
                pasteboard: clipboard, monitorDownloadFiles: false)
            defer { store.shutdown() }
            store.navigate("https://example.test/find")
            guard let id = store.selectedTab?.id else { throw Issue.state }
            let page = QuickViewTestPage(id.uuidString)
            store.pages[id] = page
            store.findQuery = scene.text
            page.findActiveMatch = scene.current
            page.findMatchCount = scene.total
            let outer = CGSize(width: width + 2 * PageFindBar.edgeInset, height: 100)
            let content = (dark ? Color.white : Color.black).frame(width: outer.width, height: outer.height)
                .overlay(alignment: .topTrailing) { PageFindBar(store: store) }
                .environment(\.colorScheme, dark ? .dark : .light)
            let root = NSHostingView(rootView: content)
            let top = PageFindBar.topInset(for: store)
            let crop = CGRect(
                x: PageFindBar.edgeInset, y: root.isFlipped ? top : outer.height - top - PageFindBar.height,
                width: width, height: PageFindBar.height)
        #else
            let registry = try FindTemplates.registry()
            guard let surface = makePresentation() else { throw Issue.state }
            let host = EidosHost(application: surface, registry: registry)
            defer { _ = host.close() }
            var unexpected = false
            host.onIntent = { _ in unexpected = true }
            #if AVEN_FIND_HORIZONTAL_OVERFLOW
                let panel = PanelSize(width: width)
                var measuredLeft: CGFloat = 0
            #endif
            func update(_ scene: Scene, initial: Bool) throws {
                var state: [String: Any] = [
                    "replace_query": scene.text, "previous": !scene.text.isEmpty,
                    "next": !scene.text.isEmpty, "close": true, "select_all": initial,
                ]
                #if AVEN_FIND_STRUCTURED_COUNT
                    if !scene.text.isEmpty {
                        state["count"] =
                            ["locale": "en-US", "current": scene.current, "total": scene.total] as [String: Any]
                    } else {
                        state["count"] = ""
                        state["spoken_count"] = ""
                    }
                #else
                    state["count"] = scene.count
                    state["spoken_count"] = scene.count.isEmpty ? "" : "Match " + scene.count
                #endif
                guard host.updateSnapshot(try JSONSerialization.data(withJSONObject: state)) else { throw Issue.state }
                #if AVEN_FIND_HORIZONTAL_OVERFLOW
                    // Measure once per snapshot at the original proposal, never at the last expanded width.
                    host.resize(size)
                    let overflow = host.horizontalOverflow
                    guard overflow.left.isFinite, overflow.left >= 0, overflow.right == 0,
                        (overflow.left > 0) == (scene.name == "long" && width == 276)
                    else {
                        log("Unexpected Find overflow at \(width) \(scene.name): \(overflow)")
                        throw Issue.image
                    }
                    measuredLeft = overflow.left
                    let expanded = width + measuredLeft
                    if measuredLeft > 0 { host.resize(CGSize(width: expanded, height: size.height)) }
                    if panel.width != expanded { panel.width = expanded }
                    log("Find \(scene.name) proposed=\(width) extra=\(measuredLeft) fitted=\(expanded)")
                #endif
            }
            #if AVEN_FIND_HORIZONTAL_OVERFLOW
                #if AVEN_FIND_PROJECTED
                    guard !checkButton && !checkClose && !checkGap else { throw Issue.state }
                    host.lifecycle(0)
                    try update(scene, initial: true)
                    let isolated = EidosProjectedInput(
                        host: host, automationID: "find.query", usesControlTextColor: true)
                    guard let projected = isolated else { throw Issue.editor }
                    let probe = EidosTemplateLayers(host: host, tintOpacityFor: "find.magnifier")
                    let bar = MountedBar(host: host, panel: panel, layers: probe, field: projected)
                    let mode = "projected"
                    let controlInk = true
                    let separateField = true
                    let useTint = true
                #elseif AVEN_FIND_COMPOSITION
                    guard let mode = ProcessInfo.processInfo.environment["AVEN_TEMPLATE_MODE"] else {
                        throw Issue.state
                    }
                    #if AVEN_FIND_ORDER
                        #if AVEN_FIND_INITIAL_FOCUS
                            let waitForFocus = mode == "stack-field-focus"
                            let inkMode = waitForFocus ? InkMode.stackField : InkMode(rawValue: mode)
                        #else
                            let inkMode = InkMode(rawValue: mode)
                        #endif
                        let controlInk = inkMode != nil
                    #else
                        let controlInk = false
                    #endif
                    guard controlInk || ["grouped", "separate", "tint", "field", "both"].contains(mode) else {
                        throw Issue.state
                    }
                    let useTint = controlInk || mode == "tint" || mode == "both"
                    let separateField = controlInk || mode == "field" || mode == "both"
                    guard !separateField || (!checkButton && !checkClose && !checkGap) else { throw Issue.state }
                    #if !AVEN_FIND_RETAINED_INPUT
                        guard !separateField || !retained else { throw Issue.state }
                    #endif
                    // Prepare every comparison cell at the final size before attachment.
                    host.lifecycle(0)
                    try update(scene, initial: true)
                    let probe = EidosTemplateProbe(host: host, tintOpacityFor: useTint ? "find.magnifier" : nil)
                    #if AVEN_FIND_INITIAL_FOCUS
                        let isolated =
                            separateField
                            ? EidosIsolatedInput(
                                host: host, automationID: "find.query", tracksLayout: true,
                                usesControlTextColor: controlInk, waitForInitialFocus: waitForFocus) : nil
                        func traceFocus(_ phase: String) {
                            if waitForFocus, let isolated { log("focus " + phase + " " + isolated.focusDiagnostics) }
                        }
                        traceFocus("prepared")
                    #elseif AVEN_FIND_ORDER
                        let isolated =
                            separateField
                            ? EidosIsolatedInput(
                                host: host, automationID: "find.query", tracksLayout: true,
                                usesControlTextColor: controlInk) : nil
                    #elseif AVEN_FIND_RETAINED_INPUT
                        let isolated =
                            separateField
                            ? EidosIsolatedInput(host: host, automationID: "find.query", tracksLayout: true) : nil
                    #else
                        let isolated = separateField ? EidosIsolatedInput(host: host, automationID: "find.query") : nil
                    #endif
                    guard !separateField || isolated != nil else {
                        log("Cannot prepare isolated field")
                        throw Issue.editor
                    }
                    #if AVEN_FIND_ORDER
                        let bar = MountedBar(
                            host: host, panel: panel, probe: probe, separate: mode != "grouped", isolated: isolated,
                            inkMode: inkMode)
                    #else
                        let bar = MountedBar(
                            host: host, panel: panel, probe: probe, separate: mode != "grouped", isolated: isolated)
                    #endif
                #elseif EIDOS_COMPOSITION_PROBE
                    guard let mode = ProcessInfo.processInfo.environment["AVEN_TEMPLATE_MODE"],
                        ["grouped", "separate"].contains(mode)
                    else { throw Issue.state }
                    let probe = EidosTemplateProbe(host: host)
                    let bar = MountedBar(host: host, panel: panel, probe: probe, separate: mode == "separate")
                #else
                    let bar = MountedBar(host: host, panel: panel)
                #endif
            #else
                let bar = MountedBar(host: host)
            #endif
            let outer = CGSize(width: width + 2 * MountedBar.edgeInset, height: 100)
            let content = (dark ? Color.white : Color.black).frame(width: outer.width, height: outer.height)
                .overlay(alignment: .topTrailing) { bar }
                .environment(\.colorScheme, dark ? .dark : .light)
            let root = NSHostingView(rootView: content)
            let top = MountedBar.edgeInset
            let crop = CGRect(
                x: MountedBar.edgeInset, y: root.isFlipped ? top : outer.height - top - MountedBar.height, width: width,
                height: MountedBar.height)
        #endif
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: outer), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = root
        #if AVEN_FIND_INITIAL_FOCUS
            traceFocus("attached")
        #endif
        defer { window.close() }
        #if EIDOS_COMPOSITION_PROBE || AVEN_FIND_PROJECTED
            defer { probe.close() }
        #endif
        #if !REFERENCE
            root.layoutSubtreeIfNeeded()
        #endif
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let deadline = ContinuousClock.now + .seconds(5)
        while !window.isKeyWindow || !NSApp.isActive {
            if ContinuousClock.now >= deadline {
                #if AVEN_FIND_INITIAL_FOCUS
                    traceFocus("activation-timeout")
                #endif
                throw Issue.activation
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #if AVEN_FIND_INITIAL_FOCUS
            traceFocus("activated")
        #endif
        #if !REFERENCE
            #if !AVEN_FIND_COMPOSITION
                try update(scene, initial: true)
            #endif
        #endif
        let full = NSRange(location: 0, length: scene.text.utf16.count)
        #if !REFERENCE
            func field(_ view: NSView, _ id: String) -> NSTextField? {
                if view.accessibilityIdentifier() == id { return view as? NSTextField }
                for child in view.subviews {
                    if let found = field(child, id) { return found }
                }
                return nil
            }
            #if AVEN_FIND_COMPOSITION
                func queryFields(_ view: NSView) -> [NSTextField] {
                    if let field = view as? NSTextField, field.accessibilityIdentifier() == "find.query" {
                        return [field]
                    }
                    return view.subviews.flatMap(queryFields)
                }
                let fields = queryFields(root)
                guard fields.count == 1, let query = fields.first else {
                    log("Mounted query fields: \(fields.count)")
                    throw Issue.editor
                }
            #else
                guard let query = field(host.root, "find.query") else { throw Issue.editor }
            #endif
        #endif
        func settle() async throws {
            for _ in 0..<3 {
                await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            }
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
        }
        while (window.firstResponder as? NSTextView)?.string != scene.text {
            if ContinuousClock.now >= deadline {
                #if AVEN_FIND_INITIAL_FOCUS
                    traceFocus("editor-timeout")
                #endif
                log("Initial editor timeout"); throw Issue.editor
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        // Both products finish their initial focus transaction before the single scene setup.
        try await settle()
        guard window.isKeyWindow, NSApp.isActive, let editor = window.firstResponder as? NSTextView,
            editor.string == scene.text, !editor.hasMarkedText()
        else { throw Issue.editor }
        let initial = editor.selectedRange()
        #if !REFERENCE
            guard query.currentEditor() === editor, initial == full else {
                log("Initial selection mismatch"); throw Issue.editor
            }
        #endif
        #if AVEN_FIND_INITIAL_FOCUS
            traceFocus("accepted")
        #endif
        var rows = [[String: Any]]()
        for (index, scene) in scenes.enumerated() {
            if index > 0 {
                log("Capturing \(theme)-\(Int(width))-\(scene.name)")
                #if REFERENCE
                    page.findActiveMatch = scene.current
                    page.findMatchCount = scene.total
                    store.findQuery = scene.text
                #else
                    try update(scene, initial: false)
                #endif
                try await settle()
                guard window.firstResponder === editor, editor.string == scene.text, !editor.hasMarkedText()
                else { throw Issue.editor }
            }
            let desired = NSRange(location: 0, length: scene.selected ? full.length : 0)
            if scene.selected { editor.selectAll(nil) } else { editor.setSelectedRange(desired) }
            if !scene.focused && !window.makeFirstResponder(nil) { throw Issue.focus }
            #if EIDOS_COMPOSITION_PROBE || AVEN_FIND_PROJECTED
                #if AVEN_FIND_RETAINED_INPUT
                    isolated?.refresh()
                #endif
                probe.refresh()
            #endif
            let trigger = ContinuousClock.now
            try await settle()
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            func validate() throws {
                guard window.isKeyWindow, NSApp.isActive else { throw Issue.activation }
                if scene.focused {
                    guard window.firstResponder === editor, editor.string == scene.text,
                        editor.selectedRange() == desired, !editor.hasMarkedText()
                    else { throw Issue.focus }
                } else {
                    guard !(window.firstResponder is NSTextView) else { throw Issue.focus }
                }
                #if !REFERENCE
                    #if AVEN_FIND_COMPOSITION
                        guard isolated?.isAligned != false, query.window === window,
                            query.isDescendant(of: host.root) != separateField
                        else {
                            log(
                                "Field attached=\(query.window === window) embedded=\(query.isDescendant(of: host.root)) hidden=\(query.isHiddenOrHasHiddenAncestor)"
                            )
                            log("Field actual=\(query.convert(query.bounds, to: host.root)) root=\(host.root.bounds)")
                            #if AVEN_FIND_RETAINED_INPUT
                                if let isolated {
                                    log("Field original=\(isolated.originalFrame) tracked=\(isolated.currentFrame)")
                                }
                            #endif
                            throw Issue.editor
                        }
                        #if AVEN_FIND_RETAINED_INPUT
                            let frame = query.convert(query.bounds, to: host.root)
                            if let isolated {
                                #if AVEN_FIND_ORDER || AVEN_FIND_PROJECTED
                                    guard isolated.usesControlTextColor == controlInk,
                                        !scene.focused || editor.selectedTextAttributes[.foregroundColor] == nil,
                                        !controlInk || !scene.focused || editor.textColor == .controlTextColor
                                    else {
                                        log("Unexpected isolated field ink or selection inheritance");
                                        throw Issue.editor
                                    }
                                #endif
                                guard frame == isolated.currentFrame,
                                    isolated.activeSelection == (scene.focused ? desired : nil)
                                else {
                                    log("Invalid isolated editor geometry or selection")
                                    throw Issue.editor
                                }
                            }
                            log("Field placement \(frame)")
                        #endif
                    #endif
                    let actualCrop = host.root.convert(host.root.bounds, to: root)
                    #if AVEN_FIND_HORIZONTAL_OVERFLOW
                        let expected = CGRect(
                            x: crop.minX - measuredLeft, y: crop.minY,
                            width: crop.width + measuredLeft, height: crop.height)
                        let remaining = host.horizontalOverflow
                        guard root.bounds.size == outer, actualCrop.maxX == crop.maxX,
                            remaining.left == 0, remaining.right == 0,
                            let container = host.root.superview,
                            container.convert(container.bounds, to: root) == expected
                        else {
                            log("Find fitted rect \(actualCrop) expected \(expected) remaining \(remaining)")
                            throw Issue.image
                        }
                    #else
                        let expected = crop
                    #endif
                    guard host.root.window === window, host.root.bounds.size == expected.size, actualCrop == expected
                    else {
                        print("mounted rect", actualCrop, "expected", expected)
                        throw Issue.image
                    }
                    guard query.stringValue == scene.text,
                        scene.focused ? query.currentEditor() === editor : query.currentEditor() == nil
                    else { throw Issue.editor }
                    if !scene.count.isEmpty {
                        guard let count = field(host.root, "find.count"), !count.isHiddenOrHasHiddenAncestor,
                            count.stringValue == scene.count
                        else { throw Issue.state }
                        #if AVEN_FIND_STRUCTURED_COUNT
                            guard count.cell?.accessibilityLabel() == "Match " + scene.count else { throw Issue.state }
                        #endif
                    } else if let count = field(host.root, "find.count"), !count.isHiddenOrHasHiddenAncestor,
                        !count.stringValue.isEmpty
                    {
                        throw Issue.state
                    }
                    guard !unexpected else { throw Issue.submission }
                #else
                    if checkAX { try validateReference(window, scene) }
                    guard store.findQuery == scene.text, store.selectedPage?.findActiveMatch == scene.current,
                        store.selectedPage?.findMatchCount == scene.total
                    else { throw Issue.state }
                #endif
            }
            try validate()
            let metadata = try Frame.capture(
                root, panel: crop, window: window, state: scene.name, dest: dest, trigger: trigger, retained: retained)
            try validate()
            #if !REFERENCE
                func descendants(_ v: NSView) -> [NSView] {
                    [v] + v.subviews.flatMap { descendants($0) }
                }
                let magnifiers = descendants(host.root).filter { $0.accessibilityIdentifier() == "find.magnifier" }
                guard magnifiers.count == 1, let magnifier = magnifiers.first,
                    FindTemplates.isDecorativeMagnifier(magnifier)
                else {
                    print(
                        "magnifier mismatch", filename, magnifiers.count, magnifiers.first?.alphaValue ?? -1,
                        magnifiers.first?.acceptsFirstResponder ?? false, magnifiers.first?.canBecomeKeyView ?? false,
                        magnifiers.first?.isAccessibilityElement() ?? false)
                    throw Issue.image
                }
                let buttons = descendants(host.root).compactMap { $0 as? NSButton }
                guard buttons.count == FindTemplates.actions.count else { throw Issue.state }
                #if EIDOS_COMPOSITION_PROBE || AVEN_FIND_PROJECTED
                    guard let symbol = magnifier as? NSImageView else { throw Issue.image }
                    var originals = [symbol]
                #endif
                for action in FindTemplates.actions {
                    let enabled = action.key == "close" || !scene.text.isEmpty
                    guard let button = buttons.first(where: { $0.accessibilityIdentifier() == "find." + action.key }),
                        button.accessibilityLabel() == action.label,
                        button.isEnabled == enabled, button.isAccessibilityEnabled() == enabled,
                        button.bounds.size == CGSize(width: 24, height: 24)
                    else {
                        print("button semantics", filename, action.key)
                        throw Issue.state
                    }
                    let images = descendants(button).compactMap { $0 as? NSImageView }
                    guard images.count == 1, let glyph = images.first, let image = glyph.image,
                        image.isTemplate, image.size == CGSize(width: 16, height: 16),
                        !glyph.isAccessibilityElement(), glyph.superview?.alphaValue == 1,
                        let expected = AvenIcon.image(action.symbol, size: 16).tiffRepresentation,
                        image.tiffRepresentation == expected
                    else {
                        print(
                            "template mismatch", filename, action.key, images.count,
                            images.first?.superview?.alphaValue ?? -1)
                        throw Issue.image
                    }
                    #if EIDOS_COMPOSITION_PROBE || AVEN_FIND_PROJECTED
                        originals.append(glyph)
                    #endif
                }
                #if EIDOS_COMPOSITION_PROBE || AVEN_FIND_PROJECTED
                    let visible = originals.filter { $0.visibleRect.contains($0.bounds) }
                    let expected = visible.count
                    guard expected >= buttons.count, originals.dropFirst().allSatisfy({ visible.contains($0) })
                    else { throw Issue.image }
                    let mounted = mode == "grouped" ? 0 : expected
                    let mirrors = descendants(root).compactMap { $0 as? NSImageView }.filter {
                        !$0.isDescendant(of: host.root) && !$0.isHiddenOrHasHiddenAncestor
                            && $0.image?.isTemplate == true
                    }
                    log(
                        "templates \(mode) \(theme)-\(Int(width))-\(scene.name) \(probe.templateCount) \(probe.mountedCount) \(mirrors.count)"
                    )
                    guard probe.templateCount == expected, probe.mountedCount == mounted, mirrors.count == mounted
                    else { throw Issue.image }
                    #if AVEN_FIND_COMPOSITION
                        #if AVEN_FIND_ORDER || AVEN_FIND_PROJECTED
                            guard probe.swiftUIPrimaryCount == 0 else { throw Issue.image }
                        #endif
                        let tinted = useTint && visible.contains(symbol)
                        guard visible.contains(symbol) == !(width == 276 && scene.name == "long"),
                            probe.tintOpacityCount == (tinted ? 1 : 0)
                        else { throw Issue.image }
                        log("composition tint=\(probe.tintOpacityCount) field=\(isolated?.isAligned == true)")
                    #endif
                    for original in visible where mode != "grouped" {
                        guard let mirror = mirrors.first(where: { $0.image === original.image }),
                            mirror.window === window, !mirror.isAccessibilityElement(), !mirror.acceptsFirstResponder,
                            mirror.hitTest(.zero) == nil,
                            original.convert(original.bounds, to: root) == mirror.convert(mirror.bounds, to: root),
                            original.isEnabled == mirror.isEnabled
                        else { throw Issue.image }
                        #if AVEN_FIND_COMPOSITION
                            if tinted && original === symbol {
                                guard let source = original.contentTintColor, let tint = mirror.contentTintColor,
                                    mirror.alphaValue == 1
                                else { throw Issue.image }
                                var matches = false
                                original.effectiveAppearance.performAsCurrentDrawingAppearance {
                                    if let actual = tint.usingColorSpace(.sRGB) {
                                        matches =
                                            actual
                                            == source.withAlphaComponent(source.alphaComponent * original.alphaValue)
                                            .usingColorSpace(.sRGB)
                                    }
                                }
                                guard matches else { throw Issue.image }
                                continue
                            }
                        #endif
                        guard original.contentTintColor == mirror.contentTintColor else { throw Issue.image }
                    }
                #endif
                if checkGap {
                    try GapCheck.run(
                        host: host.root, panel: root, crop: crop, buttons: buttons,
                        composite: dest.appendingPathComponent(filename + ".raw"),
                        report: dest.appendingPathComponent(filename + ".json"))
                    guard !unexpected else { throw Issue.submission }
                }
                if checkClose && index == scenes.count - 1 {
                    guard scene.name == "long", metadata["theme"] as? String == theme,
                        let close = buttons.first(where: { $0.accessibilityIdentifier() == "find.close" })
                    else { throw Issue.state }
                    let check = PressCheck(
                        window: window, root: root, panel: crop, button: close, enabled: true, target: .close)
                    host.onIntent = { check.receive($0) }
                    try await check.run()
                }
                if checkButton {
                    guard let next = buttons.first(where: { $0.accessibilityIdentifier() == "find.next" }) else {
                        throw Issue.state
                    }
                    let check = PressCheck(
                        window: window, root: root, panel: crop, button: next, enabled: !scene.text.isEmpty)
                    host.onIntent = { check.receive($0) }
                    try await check.run()
                }
            #endif
            rows.append(metadata)
        }
        return rows
    }
}
