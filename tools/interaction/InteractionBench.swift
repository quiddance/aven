import AppKit
import AvenKit
import os
@testable import AvenUI

enum BenchmarkError: Error {
    case unexpectedResult, lostFocus, missingWindow, unstableFrame, inconsistentPixels, wrongDestination
}

@main @MainActor
struct InteractionBench {
    static let signposter = OSSignposter(subsystem: "dev.aven.benchmark", category: .pointsOfInterest)

    static func main() {
        let arguments = CommandLine.arguments
        guard arguments.count == 4, ["native", "guest"].contains(arguments[1]),
            ["switch", "query"].contains(arguments[2]), let count = Int(arguments[3]), [12, 500].contains(count)
        else { exit(64) }
        let guest = arguments[1] == "guest"
        if guest {
            guard GuestWindow.isVirtualMac else {
                print("Guest mode requires a hidden Tart test desktop.")
                exit(64)
            }
            NSApplication.shared.setActivationPolicy(.regular)
        }
        Task {
            do {
                try await run(guest: guest, switching: arguments[2] == "switch", count: count)
                exit(0)
            } catch {
                print("Benchmark failed:", error as? BenchmarkError ?? .unexpectedResult)
                exit(1)
            }
        }
        if guest { NSApp.run() } else { CFRunLoopRun() }
        exit(1)
    }

    static func run(guest: Bool, switching: Bool, count: Int) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var workspace = Workspace()
        let queries = ["Cobalt", "Juniper"]
        let tabs = (0..<count).map { index in
            AvenTab(
                url: URL(string: "https://example.test/\(index)")!,
                title: index < 2 ? "\(queries[index]) target" : "Document \(index)")
        }
        workspace.spaces[0].tabs = tabs
        workspace.spaces[0].selectedTabID = switching ? tabs[1].id : tabs.last?.id
        let store = AvenStore(
            engine: nil, stateURL: root.appendingPathComponent("workspace.json"), pasteboard: pasteboard,
            mirror: workspace, monitorDownloadFiles: false)
        defer { store.shutdown() }
        if switching {
            for tab in tabs.prefix(2) {
                let page = QuickViewTestPage(tab.id.uuidString)
                page.nativeView.wantsLayer = true
                page.nativeView.layer?.backgroundColor = (tab.id == tabs[0].id ? NSColor.blue : NSColor.red).cgColor
                page.setVisible(tab.id == tabs[1].id)
                store.pages[tab.id] = page
            }
        } else {
            store.showCommandBar()
        }

        let window = guest ? try await GuestWindow(store: store, switching: switching) : nil
        defer { window?.close() }
        var session = CommandBarSession()
        var output = [String]()
        for index in 0...20 {
            let target = index % 2
            let tab = tabs[target]
            let query = queries[target]
            let name: StaticString = switching ? "Switch" : "Query"
            let id = signposter.makeSignpostID()
            let state = signposter.beginInterval(name, id: id, "iteration \(index) tabs \(count)")
            let start = DispatchTime.now().uptimeNanoseconds
            if switching {
                store.selectTab(tab.id)
            } else if let window {
                try window.type(query)
            } else {
                session.query = query
                session.queryChanged()
                let key = session.lookup(profileID: store.commandProfileID, addingSplit: false)
                guard let request = session.beginHistory(for: key) else { throw BenchmarkError.unexpectedResult }
                let history = try await store.commandBarHistory(matching: query)
                session.finishHistory(history, request: request, current: key)
                let rows = session.results(
                    tabs: store.commandBarTabs(matching: query), providers: store.commandBarProviders(matching: query),
                    closed: store.commandBarClosedCandidates(matching: query), excluding: [], suggestions: nil,
                    history: key,
                    ordering: .adaptive(NavigationInput.resolve(query)))
                guard case .tab(let selected) = session.selected(from: rows), selected.id == tab.id else {
                    print("Unexpected selection", index, rows.count, store.space.tabs.count)
                    throw BenchmarkError.unexpectedResult
                }
            }
            let ready = DispatchTime.now().uptimeNanoseconds
            let frames = try await window?.observe(target: target, after: start, id: id)
            signposter.endInterval(name, state)
            if switching {
                guard store.selectedTab?.id == tab.id, store.selectedPage?.nativeView.isHidden == false,
                    store.pages[tabs[1 - target].id]?.nativeView.isHidden == true, store.error == nil
                else { throw BenchmarkError.unexpectedResult }
            }
            let times = frames.map { "\($0.first - start),\($0.settled - start)" } ?? ","
            output.append(
                "\(guest ? "guest" : "native"),\(switching ? "switch" : "query"),\(count),\(index),\(ready - start),\(times)"
            )
        }
        if !switching, let window {
            try window.submit()
            guard store.selectedTab?.id == tabs[0].id, !store.commandBarPresented else {
                throw BenchmarkError.wrongDestination
            }
        }
        print(output.joined(separator: "\n"))
    }
}
