import AppKit
import AvenKit
import CoreText
import EidosHost

/// Guest-only AppKit interactions with the synthetic shared workspace.
@main
@MainActor
private final class WorkspaceHost {
    private final class Pane: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1080, height: 670), styleMask: [.titled],
        backing: .buffered, defer: false)
    private let pane = Pane(frame: NSRect(x: 0, y: 0, width: 1080, height: 670))
    private var pending: [Data] = []

    private static func requireGuest() {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        guard CommandLine.arguments.dropFirst() == ["--guest-workspace"],
            sysctlbyname("hw.model", &model, &size, nil, 0) == 0, String(cString: model).hasPrefix("VirtualMac")
        else { exit(2) }
    }

    private var keyWindow: Bool {
        NSApp.isActive && window.isVisible && window.isKeyWindow && NSApp.keyWindow === window
    }

    private func requireKey() {
        Self.requireGuest()
        guard keyWindow, pane.window === window else { exit(3) }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            precondition(ContinuousClock.now < deadline, "Timed out waiting for AppKit")
            try await Task.sleep(for: .milliseconds(10))
        }
        requireKey()
    }

    private func expect(_ marker: String) async throws {
        try await wait { !self.pending.isEmpty }
        precondition(pending == [Data(marker.utf8)], "Unexpected workspace event")
        pending.removeAll()
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    private func visible(_ view: NSView) -> Bool {
        let rect = view.convert(view.bounds, to: pane)
        return view.window === window && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
            && !rect.isEmpty && pane.bounds.contains(rect)
    }

    private func button(_ id: String) -> NSButton {
        requireKey()
        let matches = descendants(pane).compactMap { $0 as? NSButton }.filter { $0.accessibilityIdentifier() == id }
        guard matches.count == 1, let button = matches.first, visible(button), button.isEnabled,
            button.target != nil, button.action != nil
        else { fatalError("Missing or inaccessible workspace button \(id)") }
        return button
    }

    private func label(_ title: String) {
        let fields = descendants(pane).compactMap { $0 as? NSTextField }
        precondition(fields.contains { $0.stringValue == title && visible($0) }, "Missing workspace text \(title)")
    }

    private func click(_ control: NSButton, expecting marker: String) async throws {
        requireKey()
        precondition(pending.isEmpty && visible(control) && control.isEnabled)
        control.performClick(nil)
        try await expect(marker)
        pane.layoutSubtreeIfNeeded()
    }

    private func stale(_ controls: [NSButton]) async throws {
        requireKey()
        for control in controls {
            precondition(control.window == nil && control.target == nil && control.action == nil)
            control.performClick(nil)
        }
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty, "Detached workspace control emitted an intent")
    }

    private func downloadsHeader() -> (NSTextField, NSButton) {
        requireKey()
        let views = descendants(pane)
        let fields = views.compactMap { $0 as? NSTextField }.filter(\.isEditable)
        let filters = views.compactMap { $0 as? NSButton }.filter { $0.accessibilityLabel() == "Filter Downloads" }
        guard fields.count == 1, let field = fields.first, visible(field), field.isEnabled,
            field.accessibilityIdentifier() == "library.search", field.accessibilityLabel() == "Search Downloads…",
            (field.placeholderAttributedString?.string ?? field.placeholderString) == "Search Downloads…",
            filters.count == 1, let filter = filters.first, visible(filter), filter.isEnabled,
            filter.toolTip == "Filter Downloads"
        else { fatalError("Wrong Downloads header") }
        let content = descendants(filter)
        let icons = content.compactMap { $0 as? NSImageView }
        guard content.compactMap({ $0 as? NSTextField }).map(\.stringValue) == ["Filter"],
            icons.count == 1, let icon = icons.first, visible(icon), !icon.isAccessibilityElement(),
            let expected = AvenIcon.image("line.3.horizontal.decrease.circle", size: 14).tiffRepresentation,
            icon.image?.isTemplate == true, icon.image?.tiffRepresentation == expected
        else { fatalError("Wrong Downloads filter content") }
        return (field, filter)
    }

    private func verifyResults(_ expected: [String]) {
        let labels = [
            "Today", "Interrupted.zip", "Blocked.zip", "Yesterday", "Done.txt",
            "No Matches", "Try another name, source, or filter.",
        ]
        let results = descendants(pane).compactMap { $0 as? NSTextField }.filter { labels.contains($0.stringValue) }
        precondition(results.map(\.stringValue) == expected && results.allSatisfy(visible), "Wrong Downloads results")
    }

    private func searchDownloads() async throws -> (NSTextField, NSButton) {
        let (field, filter) = downloadsHeader()
        let all = ["Today", "Interrupted.zip", "Blocked.zip", "Yesterday", "Done.txt"]
        verifyResults(all)
        guard field.stringValue.isEmpty, window.makeFirstResponder(field),
            let editor = field.currentEditor() as? NSTextView
        else { fatalError("Missing Downloads editor") }
        func check(_ text: String) {
            let (current, button) = downloadsHeader()
            precondition(current === field && button === filter && field.currentEditor() === editor)
            precondition(window.firstResponder === editor && !editor.hasMarkedText() && editor.string == text)
        }
        check("")
        editor.insertText("Interrupted", replacementRange: NSRange(location: 0, length: 0))
        try await expect("edit")
        pane.layoutSubtreeIfNeeded()
        check("Interrupted")
        verifyResults(["Today", "Interrupted.zip"])
        let clear = button("library.clear")
        precondition(clear.accessibilityLabel() == "Clear Search")
        editor.insertText("x", replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
        try await expect("edit")
        pane.layoutSubtreeIfNeeded()
        check("Interruptedx")
        verifyResults(["No Matches", "Try another name, source, or filter."])
        guard let arrow = AvenIcon.image("arrow.down.circle", size: 48, bold: true).tiffRepresentation else {
            fatalError("Missing empty Downloads template")
        }
        let images = descendants(pane).compactMap { $0 as? NSImageView }.filter {
            $0.image?.tiffRepresentation == arrow
        }
        precondition(images.count == 1 && visible(images[0]) && !images[0].isAccessibilityElement())
        precondition(button("library.clear") === clear)
        try await click(clear, expecting: "clear")
        try await wait { field.currentEditor() != nil }
        check("")
        verifyResults(all)
        precondition(images[0].window == nil)
        try await stale([clear])
        return (field, filter)
    }

    private func searchArchive() async throws {
        let fields = descendants(pane).compactMap { $0 as? NSTextField }.filter(\.isEditable)
        guard fields.count == 1, let field = fields.first, visible(field), field.stringValue.isEmpty,
            field.accessibilityIdentifier() == "library.search", window.makeFirstResponder(field),
            let editor = field.currentEditor() as? NSTextView
        else { fatalError("Missing Archived Tabs editor") }
        editor.insertText("Missing", replacementRange: NSRange(location: 0, length: 0))
        try await expect("edit")
        pane.layoutSubtreeIfNeeded()
        precondition(field.currentEditor() === editor && editor.string == "Missing")
        let title = "No Archived Tabs"
        let detail = "Closed tabs appear here. Click one to restore it."
        let labels = descendants(pane).compactMap { $0 as? NSTextField }
        precondition(!labels.contains { $0.stringValue == "東京" })
        let message = labels.filter { $0.stringValue == title || $0.stringValue == detail }
        precondition(message.map(\.stringValue) == [title, detail] && message.allSatisfy(visible))
        guard let template = AvenIcon.image("archivebox", size: 48, bold: true).tiffRepresentation else {
            fatalError("Missing archive template")
        }
        let images = descendants(pane).compactMap { $0 as? NSImageView }.filter {
            $0.image?.tiffRepresentation == template
        }
        precondition(images.count == 1 && visible(images[0]) && !images[0].isAccessibilityElement())
        let clear = button("library.clear")
        try await click(clear, expecting: "clear")
        try await wait { field.currentEditor() != nil }
        precondition(field.currentEditor() === editor && editor.string.isEmpty && images[0].window == nil)
        label("東京")
        precondition(message.allSatisfy { $0.window == nil })
        precondition(
            !descendants(pane).compactMap { $0 as? NSTextField }.contains {
                $0.stringValue == title || $0.stringValue == detail
            })
        try await stale([clear])
    }

    private func retired(_ field: NSTextField, _ filter: NSButton) {
        precondition(
            field.window == nil && field.currentEditor() == nil && field.delegate == nil && field.target == nil)
        precondition(filter.window == nil && filter.target == nil && filter.action == nil)
        precondition(!descendants(pane).contains { $0.accessibilityLabel() == "Filter Downloads" })
        verifyResults([])
    }

    private func exercise(_ host: EidosHost) async throws {
        let tabID = "Spaces-AAAAAAAA-BBBB-CCCC-DDDD-000000000001-tab-AAAAAAAA-BBBB-CCCC-DDDD-000000000002"
        try await Task.sleep(for: .milliseconds(100))
        pane.layoutSubtreeIfNeeded()
        let heading = button("space-pins-disclosure")
        precondition(heading.accessibilityLabel() == "Work")
        try await click(heading, expecting: "collapse")
        heading.performClick(nil)
        precondition(pending.isEmpty)
        precondition(host.updateSnapshot(Data("show-recent".utf8)))
        pane.layoutSubtreeIfNeeded()
        label("Interrupted.zip")
        label("Done.txt")
        precondition(host.updateSnapshot(Data("hide-recent".utf8)))
        pane.layoutSubtreeIfNeeded()
        let fields = descendants(pane).compactMap { $0 as? NSTextField }
        precondition(!fields.contains { $0.stringValue == "Interrupted.zip" && visible($0) })
        let downloads = button("sidebar.downloads")
        precondition(downloads.accessibilityLabel() == "Downloads")
        try await click(downloads, expecting: "downloads")
        label("Interrupted.zip")
        label("Blocked.zip")
        label("Done.txt")
        try await stale([downloads, heading])
        let (field, filter) = try await searchDownloads()
        let back = button("library.back")
        let spaces = button("library.spaces")
        let archive = button("library.archived")
        try await click(archive, expecting: "archive")
        retired(field, filter)
        label("東京")
        try await searchArchive()
        let rows = descendants(pane).compactMap { $0 as? NSButton }.filter {
            $0.accessibilityLabel()?.hasPrefix("Restore 東京,") == true
        }
        precondition(rows.count == 1 && visible(rows[0]) && rows[0].isEnabled)
        let row = rows[0]
        precondition(row.toolTip == "Restore Tab" && row.accessibilityLabel() == "Restore 東京, archive.invalid · recent")
        let contents = descendants(row)
        let labels = contents.compactMap { $0 as? NSTextField }
        precondition(
            labels.map(\.stringValue) == ["\u{F0F0}", "東京", "archive.invalid", "recent"]
                && labels.allSatisfy(visible))
        let globe = labels[0]
        let title = labels[1]
        precondition(!globe.isAccessibilityElement())
        precondition(globe.convert(globe.bounds, to: row).maxX <= title.convert(title.bounds, to: row).minX)
        let icons = contents.compactMap { $0 as? NSImageView }
        guard icons.count == 1, let restore = icons.first, visible(restore), !restore.isAccessibilityElement(),
            let glyph = AvenIcon.image("arrow.uturn.backward", size: 16).tiffRepresentation,
            restore.image?.tiffRepresentation == glyph
        else { fatalError("Missing archive restore icon") }
        let blocked = descendants(pane).compactMap { $0 as? NSButton }.filter {
            $0.accessibilityLabel() == "Restore Internal, settings · recent · Unavailable"
        }
        precondition(blocked.count == 1 && visible(blocked[0]) && !blocked[0].isEnabled)
        let other = descendants(pane).compactMap { $0 as? NSButton }.filter {
            $0.accessibilityLabel() == "Restore Archived Tab, archive.invalid · recent"
        }
        precondition(other.count == 1 && visible(other[0]) && other[0].isEnabled)
        blocked[0].performClick(nil)
        try await Task.sleep(for: .milliseconds(100))
        try await click(row, expecting: "restore")
        let results = rows + blocked + other
        precondition(results.allSatisfy { visible($0) && !$0.isEnabled })
        for result in results { result.performClick(nil) }
        precondition(button("library.back") === back && button("library.spaces") === spaces)
        try await click(spaces, expecting: "spaces")
        try await stale(results)
        precondition(globe.window == nil)
        label("Work")
        label("Private Space Locked")
        label("Draft")
        precondition(button("library.back") === back && button("library.archived") === archive)
        let tab = button(tabID)
        try await click(back, expecting: "back")
        try await stale([back, spaces, archive, tab])
        try await click(button("sidebar.downloads"), expecting: "downloads")
        label("Interrupted.zip")
        let (nextField, nextFilter) = downloadsHeader()
        precondition(nextField !== field && nextFilter !== filter && nextField.stringValue.isEmpty)
        let reopened = button("library.spaces")
        try await click(reopened, expecting: "spaces")
        retired(nextField, nextFilter)
        let current = button(tabID)
        precondition(current !== tab && reopened !== spaces)
        try await stale([tab, spaces, back])
        try await click(current, expecting: "tab")
        try await stale([current, reopened])
        precondition(button("sidebar.downloads").accessibilityLabel() == "Downloads")
        precondition(host.close() == nil && pending.isEmpty)
    }

    private func footerControls(reversed: Bool) -> [NSButton] {
        let downloads = button("sidebar.downloads")
        let create = button("sidebar.create")
        let work = button("sidebar.space.AAAAAAAA-BBBB-CCCC-DDDD-000000000001")
        let home = button("sidebar.space.AAAAAAAA-BBBB-CCCC-DDDD-000000000012")
        let controls = [downloads, create, work, home]
        precondition(
            controls.map { $0.accessibilityLabel() } == ["View Library", "Create New", "Space Work", "Space Home"])
        precondition(work.isAccessibilitySelected() && !home.isAccessibilitySelected())
        let glyphs = ["\u{F042}", "\u{F16B}", "\u{F04D}", "\u{F10A}"]
        for (control, glyph) in zip(controls, glyphs) {
            let labels = descendants(control).compactMap { $0 as? NSTextField }
            precondition(labels.count == 1 && labels[0].stringValue == glyph && visible(labels[0]))
            precondition(!labels[0].isAccessibilityElement())
        }
        let frames = controls.map { $0.convert($0.bounds, to: pane) }
        let left = frames[reversed ? 1 : 0]
        let right = frames[reversed ? 0 : 1]
        precondition(
            frames.allSatisfy { $0.size == NSSize(width: 28, height: 28) && $0.midY == left.midY }
                && left.minX == 12 && right.maxX == 320 - 12
                && frames[3].minX - frames[2].maxX == 12 && (frames[2].midX + frames[3].midX) / 2 == 160,
            "Unexpected footer layout \(frames)")
        return controls
    }

    private func exerciseFooter() async throws {
        requireKey()
        guard let pointer = aven_footer_probe_create(1) else { fatalError("Missing footer factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] event in self?.pending.append(event) }
        host.lifecycle(0)
        pane.addSubview(host.root)
        host.resize(pane.bounds.size)
        func sample(_ step: UInt32, event: Bool = false) -> Data {
            let bytes = aven_footer_probe_sample(1, step, event ? 1 : 0)
            guard let data = bytes.data, (1...1_048_576).contains(bytes.len) else {
                fatalError("Missing footer sample \(step)")
            }
            return Data(bytes: data, count: bytes.len)
        }
        var retained: [NSButton] = []
        var find: NSTextField?
        var footerY: CGFloat?
        for step in UInt32(1)...4 {
            requireKey()
            precondition(pending.isEmpty && host.updateSnapshot(sample(step)))
            pane.layoutSubtreeIfNeeded()
            let fields = descendants(pane).compactMap { $0 as? NSTextField }.filter {
                $0.accessibilityIdentifier() == "find.query"
            }
            guard fields.count == 1, let field = fields.first, visible(field), field.stringValue == "seed",
                find == nil || find === field
            else { fatalError("Unexpected Find editor in footer frame \(step)") }
            find = field
            let controls = footerControls(reversed: step == 2)
            let y = controls[0].convert(controls[0].bounds, to: pane).midY
            if let footerY { precondition(y == footerY, "Tab overflow moved the footer") }
            footerY = y
            if step >= 3 {
                let last = descendants(pane).compactMap { $0 as? NSButton }.filter {
                    $0.accessibilityLabel() == "Page 64"
                }
                guard last.count == 1, let row = last.first, let scroll = row.enclosingScrollView,
                    let document = scroll.documentView, document.bounds.height > scroll.contentSize.height,
                    !visible(row), visible(scroll)
                else { fatalError("Expected the last tab below the visible scroll region") }
                precondition(controls.allSatisfy { $0.enclosingScrollView !== scroll })
                if step == 4 {
                    row.scrollToVisible(row.bounds)
                    try await wait { self.visible(row) }
                    precondition(controls[0].convert(controls[0].bounds, to: pane).midY == y)
                    precondition(pending.isEmpty && visible(controls[0]))
                }
            }
            if step == 4 {
                retained = controls
                break
            }
            let control = controls[step == 3 ? 3 : Int(step) - 1]
            precondition(pending.isEmpty)
            control.performClick(nil)
            try await wait { !self.pending.isEmpty }
            precondition(pending == [sample(step, event: true)], "Unexpected footer event at step \(step)")
            pending.removeAll()
            try await stale(controls)
        }
        precondition(retained.count == 4 && host.updateSnapshot(sample(5)))
        pane.layoutSubtreeIfNeeded()
        try await stale(retained)
        precondition(find?.window == nil && host.close() == nil && pending.isEmpty)
        host.root.removeFromSuperview()
    }

    private func setupButton(_ name: String, enabled: Bool = true) -> NSButton {
        let matches = descendants(pane).compactMap { $0 as? NSButton }.filter { $0.accessibilityLabel() == name }
        guard matches.count == 1, let control = matches.first, visible(control), control.isEnabled == enabled,
            control.target != nil, control.action != nil
        else { fatalError("Invalid setup button: " + name) }
        return control
    }

    private func disclosure(_ name: String, detail: String, step: UInt32) -> NSButton {
        let control = setupButton(name)
        func check(_ expanded: Bool) {
            pane.layoutSubtreeIfNeeded()
            precondition(control.isAccessibilityExpanded() == expanded && pending.isEmpty)
            if expanded {
                label(detail)
            } else {
                precondition(!descendants(pane).contains { ($0 as? NSTextField)?.stringValue == detail && visible($0) })
            }
        }
        // Refresh keeps the open explanation. Collapse it on the second frame.
        check(step == 2)
        if step < 3 {
            control.performClick(nil)
            check(step == 1)
        }
        return control
    }

    private func setupControls(_ page: UInt32, step: UInt32) -> (controls: [NSControl], activate: NSControl?) {
        requireKey()
        switch page {
        case 1:
            label("Aven Armour")
            let marks = descendants(pane).compactMap { $0 as? NSTextField }.filter { $0.stringValue == "\u{F1F4}" }
            precondition(marks.count == 1 && visible(marks[0]))
            precondition(marks[0].font?.familyName == "Aven Interface Icons" && marks[0].font?.pointSize == 22)
            label("A quieter page.")
            label("Less cross-site tracking.")
            let about = disclosure(
                "About Aven Armour",
                detail:
                    "Uses Aven’s filter lists across profiles. Site exceptions are kept. Choices save at the end of setup.",
                step: step)
            let switches = descendants(pane).compactMap { $0 as? NSSwitch }
            precondition(switches.count == 2)
            let controls = ["Block ads", "Block trackers"].enumerated().map { index, name -> NSSwitch in
                guard let control = switches.first(where: { $0.accessibilityLabel() == name }),
                    visible(control), control.isEnabled, control.state == (Int(step) <= index + 1 ? .on : .off)
                else { fatalError("Invalid setup switch: " + name) }
                return control
            }
            return ([controls[0], controls[1], about], step < 3 ? controls[Int(step) - 1] : nil)
        case 2:
            let name = "Make Aven Default…"
            if step == 3 {
                label("Aven is your default")
                label("You’re all set for links from other apps.")
                precondition(!descendants(pane).contains { ($0 as? NSButton)?.accessibilityLabel() == name })
                return ([], nil)
            }
            label("Make yourself at home")
            label("Open links from mail, messages and other apps here.")
            label(step == 1 ? "macOS will ask you to confirm." : "Available in the full Aven app.")
            let control = setupButton(name, enabled: step == 1)
            if step == 2 {
                control.performClick(nil)
                precondition(pending.isEmpty)
            }
            return ([control], step == 1 ? control : nil)
        case 3:
            label("Default search engine")
            let about = disclosure(
                "Where this applies",
                detail: "Applies to your current profile and profiles created during onboarding. "
                    + "Save and Continue saves search and blocking choices. "
                    + "Change them anytime in Settings.",
                step: step)
            let titles = Self.setupEngineTitles
            let buttons = descendants(pane).compactMap { $0 as? NSButton }.filter { $0 !== about }
            precondition(buttons.map(\.title) == titles)
            let selected = [0, 2, 1][Int(step) - 1]
            for (index, button) in buttons.enumerated() {
                precondition(visible(button) && button.isEnabled && button.state == (index == selected ? .on : .off))
            }
            return (buttons + [about], step < 3 ? buttons[step == 1 ? 2 : 1] : nil)
        default:
            fatalError("Unknown synthetic setup page")
        }
    }

    private static let setupEngineTitles = [
        "DuckDuckGo  duckduckgo.com", "Google  google.com", "Microsoft Bing  bing.com",
        "Brave  search.brave.com", "Ecosia  ecosia.org",
    ]

    private func lessonControls(_ page: UInt32, step: UInt32, body: NSView, scroll: NSScrollView)
        -> (controls: [NSControl], activate: NSControl?)
    {
        let content = descendants(body)
        func reveal(_ view: NSView) {
            precondition(view.isDescendant(of: body))
            view.scrollToVisible(view.bounds)
            pane.layoutSubtreeIfNeeded()
            precondition(visible(view))
        }
        @discardableResult
        func caption(_ name: String) -> NSTextField {
            let fields = content.compactMap { $0 as? NSTextField }.filter { $0.stringValue == name }
            guard fields.count == 1, let field = fields.first else { fatalError("Missing setup caption " + name) }
            reveal(field)
            return field
        }
        func button(_ name: String) -> NSButton {
            let control = setupButton(name)
            let labels = descendants(control).compactMap { $0 as? NSTextField }.filter(visible)
            precondition(labels.map(\.stringValue) == [name])
            return control
        }
        let ready = page == 5
        let back = button("Back")
        let primary = button(ready ? "Start Browsing" : "Continue")
        let footer = ready ? [back, primary] : [button("Skip Setup"), back, primary]
        let before = footer.map { $0.convert($0.bounds, to: nil) }
        let viewport = scroll.convert(scroll.bounds, to: nil)
        precondition(footer.allSatisfy { !$0.isDescendant(of: body) })
        precondition(before.allSatisfy { $0.maxY <= viewport.minY && abs($0.midY - before[0].midY) < 1 })
        for (left, right) in zip(before, before.dropFirst()) { precondition(left.maxX <= right.minX) }
        defer { precondition(footer.map { $0.convert($0.bounds, to: nil) } == before) }

        let switches = content.compactMap { $0 as? NSSwitch }
        if ready {
            precondition(!content.contains { ($0 as? NSTextField)?.stringValue == "Couldn’t save setup." })
            caption(step < 3 ? "Make yourself at home." : "Make yourself\nat home.")
            caption("Aven is ready for you.")
            caption("Want a quick look around?")
            caption("Explore Aven")
            let explore = button("Explore Aven")
            precondition(explore.isDescendant(of: body))
            let name = "Share diagnostics with Aven"
            if step == 3 {
                precondition(switches.isEmpty && !content.contains { ($0 as? NSTextField)?.stringValue == name })
                return ([back, primary, explore], primary)
            }
            caption(name)
            caption("Change anytime in Settings → Privacy.")
            guard switches.count == 1, let toggle = switches.first, toggle.accessibilityLabel() == name,
                toggle.isEnabled, toggle.state == (step == 1 ? .on : .off)
            else { fatalError("Unexpected Ready reporting choice") }
            reveal(toggle)
            if step == 2 { reveal(explore) }
            return ([back, primary, explore, toggle], step == 1 ? (toggle as NSControl) : explore)
        }

        precondition(switches.isEmpty)
        let lessons = [
            (
                "Spaces and profiles", "A place for every part of your life. Separate profiles keep sign-ins apart.",
                "Switch Spaces at the bottom of the sidebar.", "\u{F04E}", "Project brief"
            ),
            (
                "Command bar", "Tabs, history and the web. One place to find them.",
                "Press ⌘T to open the command bar.", "\u{F132}", "Search for trail"
            ),
            (
                "Glance", "A small window for a quick detour.",
                "Choose New Glance… from the File menu.", "\u{F003}", "Field Notes"
            ),
        ]
        let (title, detail, instruction, glyph, example) = lessons[Int(step) - 1]
        caption(title)
        caption(detail)
        caption(instruction)
        let symbol = caption(glyph)
        precondition(symbol.font?.familyName == "Aven Interface Icons" && symbol.font?.pointSize == 12)
        caption(example)
        return (footer, step == 1 ? primary : step == 2 ? back : footer[0])
    }

    private func composedSetupControls(_ page: UInt32, step: UInt32) -> (controls: [NSControl], activate: NSControl?) {
        let scrolls = descendants(pane).compactMap { $0 as? NSScrollView }.filter(visible)
        guard scrolls.count == 1, let body = scrolls[0].documentView else {
            fatalError("Expected one scrollable setup body")
        }
        if page == 5 || page == 6 { return lessonControls(page, step: step, body: body, scroll: scrolls[0]) }
        let title = page == 3 ? "Save and Continue" : page == 2 && step < 3 ? "Not Now" : "Continue"
        let back = setupButton("Back")
        let skip = setupButton("Skip Setup")
        let primary = setupButton(title)
        let buttons = [back, skip, primary]
        let viewport = scrolls[0].convert(scrolls[0].bounds, to: nil)
        for (button, name) in zip(buttons, ["Back", "Skip Setup", title]) {
            precondition(!button.isDescendant(of: body))
            precondition(button.convert(button.bounds, to: nil).maxY <= viewport.minY)
            let labels = descendants(button).compactMap { $0 as? NSTextField }.filter(visible)
            precondition(labels.map(\.stringValue) == [name])
        }
        let frames = buttons.map { $0.convert($0.bounds, to: pane) }
        precondition(frames[0].maxX <= frames[1].minX && frames[1].maxX <= frames[2].minX)
        precondition(frames.allSatisfy { abs($0.midY - frames[0].midY) < 1 })
        let content = descendants(body)
        switch page {
        case 1:
            let switches = content.compactMap { $0 as? NSSwitch }
            guard switches.count == 2,
                let ads = switches.first(where: { $0.accessibilityLabel() == "Block ads" }),
                let trackers = switches.first(where: { $0.accessibilityLabel() == "Block trackers" })
            else { fatalError("Missing composed setup switches") }
            precondition(switches.allSatisfy { visible($0) && $0.isEnabled })
            precondition(ads.state == (step == 1 ? .on : .off) && trackers.state == .on)
            let action: NSControl = step == 1 ? (ads as NSControl) : (step == 2 ? back : skip)
            return ([ads, trackers, back, skip, primary], action)
        case 2:
            let name = "Make Aven Default…"
            if step == 3 {
                label("Aven is your default")
                precondition(!content.contains { ($0 as? NSButton)?.accessibilityLabel() == name })
                return (buttons, primary)
            }
            let request = setupButton(name)
            precondition(request.isDescendant(of: body))
            return (buttons + [request], step == 1 ? primary : request)
        case 3:
            let options = content.compactMap { $0 as? NSButton }.filter {
                $0.accessibilityLabel() != "Where this applies"
            }
            precondition(options.map(\.title) == Self.setupEngineTitles)
            let selected = step == 1 ? 0 : 2
            for (index, option) in options.enumerated() {
                precondition(option.isEnabled && option.state == (index == selected ? .on : .off))
            }
            return (options + buttons, step == 1 ? options[2] : step == 2 ? primary : back)
        default:
            fatalError("Unknown setup page")
        }
    }

    private func exerciseSetup(_ page: UInt32, composed: Bool = false) async throws {
        requireKey()
        let root = composed ? aven_setup_page_create(1, page) : aven_setup_probe_create(1, page)
        guard let pointer = root else { fatalError("Missing setup factory") }
        let host = EidosHost(application: pointer, registry: EidosNativeRegistry())
        host.onIntent = { [weak self] event in self?.pending.append(event) }
        host.lifecycle(0)
        pane.addSubview(host.root)
        host.resize(CGSize(width: 460, height: 400))
        func sample(_ step: UInt32, event: Bool = false) -> Data {
            let bytes =
                composed
                ? aven_setup_page_sample(1, page, step, event ? 1 : 0)
                : aven_setup_probe_sample(1, page, step, event ? 1 : 0)
            guard let data = bytes.data, (1...4096).contains(bytes.len) else {
                fatalError("Missing setup sample \(page)/\(step)")
            }
            return Data(bytes: data, count: bytes.len)
        }
        var retired: [() -> Void] = []
        for step in UInt32(1)...4 {
            requireKey()
            precondition(pending.isEmpty && host.updateSnapshot(step == 4 ? Data() : sample(step)))
            pane.layoutSubtreeIfNeeded()
            retired.forEach { $0() }
            precondition(pending.isEmpty, "Retired setup control emitted an intent")
            if step == 4 {
                let controls = descendants(host.root).compactMap { $0 as? NSControl }
                precondition(controls.allSatisfy { composed && $0 is NSScroller })
                break
            }
            let (controls, activate) =
                composed
                ? composedSetupControls(page, step: step) : setupControls(page, step: step)
            // Retain the real target to simulate a queued event across replacement.
            retired = controls.map { control in
                guard let target = control.target, let action = control.action else {
                    fatalError("Missing setup target")
                }
                return {
                    self.requireKey()
                    precondition(control.window == nil && control.target == nil && control.action == nil)
                    precondition(NSApp.sendAction(action, to: target, from: control))
                }
            }
            guard let activate else { continue }
            precondition(visible(activate) && activate.isEnabled && pending.isEmpty)
            if let toggle = activate as? NSSwitch, let target = toggle.target, let selector = toggle.action {
                toggle.state = .off
                precondition(NSApp.sendAction(selector, to: target, from: toggle))
            } else if let button = activate as? NSButton {
                button.performClick(nil)
            } else {
                fatalError("Missing setup action")
            }
            try await wait { !self.pending.isEmpty }
            precondition(pending == [sample(step, event: true)], "Unexpected setup intent \(page)/\(step)")
            pending.removeAll()
            // Only the local disclosure is independent of the consumed draft grant.
            let choices = controls.prefix(composed || page == 2 ? controls.count : controls.count - 1)
            precondition(choices.allSatisfy { !$0.isEnabled }, "Setup choices still enabled on page \(page)")
            if composed {
                // A delivery spends both the body and navigation grant.
                if page == 3 {
                    let options = controls.prefix(Self.setupEngineTitles.count).compactMap { $0 as? NSButton }
                    precondition(options.map(\.title) == Self.setupEngineTitles)
                    options[1].performClick(nil)
                    precondition(options[1].state == .off && options[2].state == .on)
                }
                setupButton("Back", enabled: false).performClick(nil)
                await Task.yield()
                precondition(pending.isEmpty)
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        requireKey()
        precondition(pending.isEmpty && host.close() == nil)
        host.root.removeFromSuperview()
    }

    private func run() async throws {
        Self.requireGuest()
        let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let icons = folder.appendingPathComponent("AvenIcons.ttf")
        precondition(CTFontManagerRegisterFontsForURL(icons as CFURL, .process, nil), "Missing AvenIcons.ttf")
        defer { CTFontManagerUnregisterFontsForURL(icons as CFURL, .process, nil) }
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = pane
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        try await wait { self.keyWindow }
        precondition(window.makeFirstResponder(pane) && window.firstResponder === pane)
        guard let pointer = aven_workspace_probe_create(1) else { fatalError("Missing workspace factory") }
        let registry = EidosNativeRegistry()
        for (key, size) in [
            ("play.fill", 16), ("pause.fill", 16), ("line.3.horizontal.decrease.circle", 14), ("arrow.down.circle", 48),
            ("archivebox", 48), ("arrow.uturn.backward", 16),
        ] {
            let bold = size == 48
            precondition(AvenIconCatalog.commands(for: key, bold: bold)?.isEmpty == false)
            registry.registerTemplateImage(key, image: AvenIcon.image(key, size: CGFloat(size), bold: bold))
            precondition(registry.hasTemplateImage(key))
        }
        let host = EidosHost(application: pointer, registry: registry)
        host.onIntent = { [weak self] marker in self?.pending.append(marker) }
        host.lifecycle(0)
        pane.addSubview(host.root)
        host.resize(pane.bounds.size)
        try await exercise(host)
        host.root.removeFromSuperview()
        try await exerciseFooter()
        for page in UInt32(1)...3 { try await exerciseSetup(page) }
        for page in UInt32(1)...3 { try await exerciseSetup(page, composed: true) }
        for page in UInt32(5)...6 { try await exerciseSetup(page, composed: true) }
    }

    static func main() {
        requireGuest()
        let app = NSApplication.shared
        precondition(app.setActivationPolicy(.regular))
        Task {
            do {
                try await WorkspaceHost().run()
                print("PASS AppKit workspace")
                exit(0)
            } catch { exit(1) }
        }
        app.run()
    }
}
