import AppKit
import AvenKit
import ScreenCaptureKit
import SwiftUI
import os
@testable import AvenUI

private struct SwitchingView: View {
    @ObservedObject var store: AvenStore

    var body: some View {
        PageHost(page: store.selectedPage, retainedPages: store.pagesForTabSwitching)
    }
}

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class GuestWindow {
    private let window: KeyWindow
    private let filter: SCContentFilter
    private let configuration = SCStreamConfiguration()
    private var previous = Data()
    private var references: [Int: Data] = [:]

    static var isVirtualMac: Bool {
        var model = [CChar](repeating: 0, count: 128)
        var size = model.count
        return sysctlbyname("hw.model", &model, &size, nil, 0) == 0 && String(cString: model).hasPrefix("VirtualMac")
    }

    init(store: AvenStore, switching: Bool) async throws {
        let size = NSSize(width: 960, height: 700)
        let panel = KeyWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window = panel
        panel.isReleasedWhenClosed = false
        if switching {
            panel.contentView = NSHostingView(rootView: SwitchingView(store: store))
        } else {
            panel.contentView = NSHostingView(rootView: CommandBar(store: store))
        }
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(500))
        let content = try await SCShareableContent.currentProcess
        guard let ownWindow = content.windows.first(where: { $0.windowID == panel.windowNumber }),
            panel.isKeyWindow, ownWindow.isOnScreen
        else {
            print(
                "Window status", panel.isKeyWindow, panel.isVisible, NSApp.isActive, content.windows.count,
                content.windows.first(where: { $0.windowID == panel.windowNumber })?.isOnScreen == true)
            throw BenchmarkError.missingWindow
        }
        filter = SCContentFilter(desktopIndependentWindow: ownWindow)
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        // Inside the top result's title, below the editor and clear of its blinking caret.
        configuration.sourceRect = CGRect(x: 200, y: 248, width: 256, height: 32)
        configuration.width = 256
        configuration.height = 32
        for _ in 0..<10 {
            previous = try await pixels()
            try await Task.sleep(for: .milliseconds(120))
            if try await pixels() == previous { return }
        }
        throw BenchmarkError.unstableFrame
    }

    func close() { window.close() }

    func type(_ query: String) throws {
        guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
            throw BenchmarkError.lostFocus
        }
        editor.insertText(query, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        guard editor.string == query else { throw BenchmarkError.unexpectedResult }
    }

    func submit() throws {
        guard let editor = window.firstResponder as? NSTextView else { throw BenchmarkError.lostFocus }
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    }

    private func pixels() async throws -> Data {
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        guard window.isKeyWindow, window.isVisible, let data = image.dataProvider?.data else {
            throw BenchmarkError.lostFocus
        }
        return data as Data
    }

    func observe(target: Int, after start: UInt64, id: OSSignpostID) async throws -> (first: UInt64, settled: UInt64) {
        var first: UInt64?
        var lastChange = start
        var stableSamples = 0
        while DispatchTime.now().uptimeNanoseconds - start < 3_000_000_000 {
            let current = try await pixels()
            let now = DispatchTime.now().uptimeNanoseconds
            if current != previous {
                previous = current
                lastChange = now
                stableSamples = 0
                if first == nil {
                    InteractionBench.signposter.emitEvent("FirstChange", id: id)
                    first = now
                }
                InteractionBench.signposter.emitEvent("Change", id: id)
            } else if let first {
                stableSamples += 1
                if stableSamples >= 3, now - lastChange >= 100_000_000 {
                    guard references[1 - target] != current, references[target] == nil || references[target] == current
                    else { throw BenchmarkError.inconsistentPixels }
                    references[target] = current
                    return (first, lastChange)
                }
            }
        }
        throw BenchmarkError.unstableFrame
    }
}
