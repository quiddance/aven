import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class LibraryViewTests: XCTestCase {
    @MainActor
    func testSectionChangesKeepTheNativeSearchEditorQueryAndDownloadFilters() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = AvenStore(
            engine: nil, stateURL: root.appendingPathComponent("workspace.json"), pasteboard: board,
            mediaLibrary: MediaLibrary(roots: []))
        defer { store.shutdown() }
        store.downloads.filter.query = "existing query"
        store.downloads.filter.kind = .document
        store.downloads.filter.state = .complete
        store.downloads.filter.profile = store.space.profileID
        let filter = store.downloads.filter
        let drag = TabDragSession()
        func content(_ section: LibrarySection, scheme: ColorScheme = .light) -> some View {
            LibraryView(
                store: store, section: section, editSpace: { _, _ in }, editTab: { _, _ in }, removeSpace: { _ in }
            )
            .environmentObject(drag).environment(\.colorScheme, scheme)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        let host = NSHostingView(rootView: content(.media))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 700), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(100))
        let field = try XCTUnwrap(searchField(in: host))
        XCTAssertEqual(field.stringValue, "existing query")
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("retained query", replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 3, length: 4))
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(store.downloads.filter, filter, "Media search must not change the Downloads filter")
        for (section, prompt) in [
            (LibrarySection.downloads, "Search Downloads…"), (.archived, "Search Archived Tabs…"),
            (.media, "Search Media & Clipboard…"),
        ] {
            host.rootView = content(section)
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let current = try XCTUnwrap(searchField(in: host))
            XCTAssertTrue(current === field, "Changing results must retain the native text field")
            XCTAssertEqual(current.placeholderString, prompt)
            XCTAssertEqual(current.stringValue, "retained query")
            XCTAssertTrue(current.currentEditor() === editor)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 3, length: 4))
        }
        XCTAssertEqual(store.downloads.filter.query, "retained query")
        XCTAssertEqual(store.downloads.filter.kind, filter.kind)
        XCTAssertEqual(store.downloads.filter.state, filter.state)
        XCTAssertEqual(store.downloads.filter.profile, filter.profile)
        host.rootView = content(.spaces)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(searchField(in: host), "Spaces intentionally has no search field")
        host.rootView = content(.media)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(searchField(in: host)?.stringValue, "retained query")

        let secondHost = NSHostingView(rootView: content(.downloads))
        let secondWindow = NSWindow(
            contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
        secondWindow.isReleasedWhenClosed = false
        secondWindow.contentView = secondHost
        secondWindow.makeKeyAndOrderFront(nil)
        defer { secondWindow.contentView = nil; secondWindow.close() }
        try await Task.sleep(for: .milliseconds(100))
        let secondField = try XCTUnwrap(searchField(in: secondHost))
        XCTAssertTrue(secondWindow.makeFirstResponder(secondField))
        let secondEditor = try XCTUnwrap(secondField.currentEditor() as? NSTextView)
        secondEditor.selectAll(nil)
        secondEditor.insertText("other window", replacementRange: secondEditor.selectedRange())
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(store.downloads.filter.query, "other window")
        XCTAssertEqual(searchField(in: host)?.stringValue, "retained query", "Media query stays local")
        host.rootView = content(.archived)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(searchField(in: host)?.stringValue, "retained query", "Archive query stays local")
        host.rootView = content(.downloads)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(secondField.stringValue, "retained query", "Both Downloads fields follow the active query")
        secondEditor.selectAll(nil)
        secondEditor.insertText("shared download query", replacementRange: secondEditor.selectedRange())
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(searchField(in: host)?.stringValue, "shared download query")
        XCTAssertEqual(store.downloads.filter.query, "shared download query")
        XCTAssertEqual(store.downloads.filter.kind, filter.kind)
        XCTAssertEqual(store.downloads.filter.state, filter.state)
        XCTAssertEqual(store.downloads.filter.profile, filter.profile)

        let returned = try XCTUnwrap(searchField(in: host))
        XCTAssertTrue(window.makeFirstResponder(returned))
        let returnedEditor = try XCTUnwrap(returned.currentEditor() as? NSTextView)
        returnedEditor.selectAll(nil)
        returnedEditor.insertText("", replacementRange: returnedEditor.selectedRange())
        board.setString("Notes for the current website", forType: .string)
        store.clipboard.activate(for: store)
        store.clipboard.capture()
        let file = root.appendingPathComponent("Project notes.txt")
        try Data("Library layout fixture".utf8).write(to: file)
        store.downloads.receive(
            DownloadRecord(
                id: UUID().uuidString, profile: store.space.profileID, name: file.lastPathComponent, path: file.path,
                source: "https://example.test/notes.txt", mime: "text/plain", state: .complete, started: Date()))
        store.navigate("https://example.test/design-notes")
        store.closeTab(try XCTUnwrap(store.selectedTab?.id))
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            for section in [LibrarySection.media, .downloads, .archived, .spaces] {
                window.setContentSize(NSSize(width: section == .spaces ? 840 : 440, height: 700))
                host.rootView = content(section, scheme: scheme)
                try await Task.sleep(for: .milliseconds(150))
                host.layoutSubtreeIfNeeded()
                try snapshot(host, name: "library-\(section.rawValue)-\(name)")
            }
        }
    }

    @MainActor
    private func searchField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { self.searchField(in: $0) }.first
    }

    @MainActor
    private func snapshot(_ host: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["AVEN_MEDIA_RENDERS"] else { return }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
