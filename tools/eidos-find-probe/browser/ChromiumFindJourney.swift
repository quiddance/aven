import AppKit
import AvenBridge
import AvenKit
import Darwin
import EidosHost

// Compiled only into the dedicated guest library. Chromium starts before AvenUI,
// so the guest launcher must independently check the executable and fresh paths.
@MainActor
final class ChromiumFindJourney {
    private static var projection: EidosProjectedInput?
    private static var fallback = false
    static private(set) var running = false
    static private(set) var finished = false

    static func presented(_ input: EidosProjectedInput?) {
        if input == nil { fallback = true }
        projection = input
    }

    // Foundation may present /private/tmp as /tmp. Compare the physical path literally.
    private static func directoryFailure(_ path: String, mode: mode_t? = nil) -> String? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return "stat" }
        guard info.st_mode & S_IFMT == S_IFDIR else { return "type" }
        guard info.st_uid == geteuid() else { return "owner" }
        if let mode, info.st_mode & 0o777 != mode { return "mode" }
        guard let physical = Darwin.realpath(path, nil) else { return "resolution" }
        defer { free(physical) }
        guard String(cString: physical) == path else { return "canonical path" }
        return nil
    }

    private static func guestHome() -> URL? {
        func refused(_ category: String) -> URL? {
            fputs("Refused Chromium Find \(category)\n", stderr)
            return nil
        }
        let env = ProcessInfo.processInfo.environment
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        let prefix = "/private/tmp/aven-find-"
        var info = stat()
        guard !running, env["AVEN_FIND_GUEST"] == "1",
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { return refused("guest") }
        guard let home = env["HOME"] else { return refused("home missing") }
        guard let uuid = UUID(uuidString: String(home.dropFirst(prefix.count))), home == prefix + uuid.uuidString
        else { return refused("home format") }
        guard env["CFFIXED_USER_HOME"] == home else { return refused("fixed home") }
        guard env["AVEN_WORKSPACE_PATH"] == home + "/fixture/workspace.json" else { return refused("workspace") }
        guard env["AVEN_FIND_RESULT"] == home + "/result.txt" else { return refused("result path") }
        guard env["TMPDIR"] == home + "/tmp/" else { return refused("temporary path") }
        if let failure = directoryFailure(home, mode: 0o700) { return refused("home " + failure) }
        if let failure = directoryFailure(home + "/tmp") { return refused("temporary " + failure) }
        if let failure = directoryFailure(home + "/profiles") { return refused("profiles " + failure) }
        guard
            lstat(home + "/result.txt", &info) != 0, errno == ENOENT
        else { return refused("result slot") }
        guard
            Array(CommandLine.arguments.dropFirst()) == [
                "--no-first-run", "--no-default-browser-check", "--no-startup-window", "--disable-sync",
                "--disable-background-networking", "--use-mock-keychain", "--mute-audio", "--disable-extensions",
                "--host-resolver-rules=MAP * ~NOTFOUND", "--user-data-dir=" + home + "/profiles",
                "--aven-find-journey", "about:blank",
            ]
        else { return refused("arguments") }
        guard mkdir(home + "/fixture", 0o700) == 0 else { return refused("fixture slot") }
        return URL(fileURLWithPath: home, isDirectory: true)
    }

    static func start(_ engine: AVEngine) -> AvenWindowController? {
        guard let home = guestHome() else {
            NSApp.setActivationPolicy(.prohibited)
            NSApp.terminate(nil)
            return nil
        }
        running = true
        let folder = home.appendingPathComponent("fixture", isDirectory: true)
        let workspace = folder.appendingPathComponent("workspace.json")
        NSApp.setActivationPolicy(.regular)
        let controller = AvenWindowController(engine: engine, stateURL: workspace)
        Task { @MainActor in
            var result = "FAIL: startup"
            if let window = controller.window, controller.store.workspaceURL == workspace,
                controller.store.engine === engine, controller.store.error == nil, controller.store.selectedTab == nil
            {
                controller.showFrontWindow()
                NSApp.activate(ignoringOtherApps: true)
                let journey = ChromiumFindJourney(store: controller.store, window: window)
                do {
                    try await journey.run(folder)
                    result = "PASS: Chromium Find"
                } catch {
                    result = Self.fallback ? "FAIL: native fallback" : "FAIL: " + journey.step
                }
            }
            do {
                try Data((result + "\n").utf8).write(
                    to: home.appendingPathComponent("result.txt"), options: .withoutOverwriting)
            } catch {
                fputs("Cannot record Chromium Find result\n", stderr)
            }
            finished = true
            NSApp.terminate(nil)
        }
        return controller
    }

    private let store: AvenStore
    private let window: NSWindow
    private var step = "activation"
    private enum Failure: Error { case invalid }

    private init(store: AvenStore, window: NSWindow) {
        self.store = store
        self.window = window
    }

    private func wait(_ name: String, until ready: () -> Bool) async throws {
        step = name
        let deadline = ContinuousClock.now + .seconds(8)
        while !Self.fallback && store.error == nil && ContinuousClock.now < deadline {
            if NSApp.isActive && window.isKeyWindow && ready() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw Failure.invalid
    }

    private func load(_ title: String, body: String, in folder: URL) async throws -> AVPage {
        step = "fixture " + title
        let file = folder.appendingPathComponent(title + ".html")
        let html = """
            <!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'">
            <title>\(title)</title><p>\(body)</p>
            """
        try Data(html.utf8).write(to: file, options: .withoutOverwriting)
        store.navigate(file.absoluteString)
        try await wait("load " + title) {
            guard let page = store.selectedPage, let document = page.profileDocument, !document.isEmpty else {
                return false
            }
            return page.committedURL == file && !page.loading && page.failure == nil && page.title == title
                && page.nativeView.window === window && !page.screenshotViewport.isEmpty
        }
        guard let page = store.selectedPage else { throw Failure.invalid }
        // A real compositor response, kept in memory only.
        var rendered = false
        page.captureScreenshot(in: NSRect(x: 0, y: 0, width: 1, height: 1)) { image in
            Task { @MainActor in rendered = image?.isValid == true }
        }
        try await wait("render " + title) { rendered && store.selectedPage === page }
        return page
    }

    private func control<T: NSView>(_ name: String) -> T? {
        func match(_ view: NSView) -> T? {
            if view.accessibilityIdentifier() == name, let found = view as? T { return found }
            for child in view.subviews {
                if let found = match(child) { return found }
            }
            return nil
        }
        guard let root = window.contentView else { return nil }
        return match(root)
    }

    private func open(_ expected: String) async throws {
        Self.projection = nil
        store.performCommand(.find)
        try await wait("projected editor") {
            guard let query: NSTextField = control("find.query"), let editor = query.currentEditor() as? NSTextView
            else { return false }
            return store.findPresented && Self.projection?.activeSelection != nil && window.firstResponder === editor
                && editor.string == expected
        }
    }

    private func edit(_ text: String) async throws {
        step = "edit"
        guard Self.projection?.activeSelection != nil, let query: NSTextField = control("find.query"),
            let editor = query.currentEditor() as? NSTextView, window.firstResponder === editor
        else { throw Failure.invalid }
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await wait("committed edit") {
            store.findQuery == text && query.currentEditor() === editor && Self.projection?.activeSelection != nil
        }
    }

    private func count(_ page: AVPage, _ total: Int, _ ordinal: Int? = nil) async throws {
        try await wait("count \(ordinal ?? -1) of \(total)") {
            let current = page.findActiveMatch
            guard store.selectedPage === page, page.findMatchCount == total,
                ordinal.map({ $0 == current }) ?? (1...3).contains(current),
                let field: NSTextField = control("find.count"), !field.isHiddenOrHasHiddenAncestor,
                Self.projection?.isAligned == true
            else { return false }
            let label = "\(current) of \(total)"
            return field.stringValue == label && field.cell?.accessibilityLabel() == "Match " + label
        }
    }

    private func click(_ name: String) throws {
        step = name
        guard let button: NSButton = control(name), button.isEnabled, !button.isHiddenOrHasHiddenAncestor,
            button.window === window, window.isKeyWindow, Self.projection?.isAligned == true
        else { throw Failure.invalid }
        button.performClick(nil)
    }

    private func closed(_ page: AVPage) async throws {
        try await wait("retire") {
            !store.findPresented && page.findMatchCount == 0 && Self.projection?.isAligned == false
                && (control("find.query") as NSTextField?) == nil && (control("find.count") as NSTextField?) == nil
        }
    }

    private func run(_ folder: URL) async throws {
        try await wait("activation") { true }
        let second = try await load("Second", body: "needle", in: folder)
        guard let tab = store.selectedTab?.id else { throw Failure.invalid }
        let first = try await load("First", body: "needle one needle two needle", in: folder)
        guard first !== second, store.selectedTab?.id != tab else { throw Failure.invalid }
        try await open("")
        try await edit("needle")
        try await count(first, 3)
        let start = first.findActiveMatch
        try click("find.next")
        try await count(first, 3, start % 3 + 1)
        try click("find.previous")
        try await count(first, 3, start)
        store.performCommand(.find)
        try await wait("refocus") { Self.projection?.activeSelection != nil }
        try await edit("absent zyx")
        try await count(first, 0, 0)
        try await edit("")
        try await wait("clear") {
            guard let field: NSTextField = control("find.count"), let next: NSButton = control("find.next"),
                let previous: NSButton = control("find.previous")
            else { return false }
            return field.isHiddenOrHasHiddenAncestor && !next.isEnabled && !previous.isEnabled
        }
        try click("find.close")
        try await closed(first)
        try await open("")
        try await edit("needle")
        try await count(first, 3)
        store.selectTab(tab)
        try await closed(first)
        try await wait("switch") { store.selectedPage === second && second.nativeView.window === window }
        try await open("needle")
        try await count(second, 1, 1)
        try click("find.close")
        try await closed(second)
    }
}
