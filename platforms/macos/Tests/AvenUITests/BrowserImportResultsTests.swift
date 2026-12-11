import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class BrowserImportResultsTests: XCTestCase {
    func testMixedReportKeepsSuccessesSeparateFromFailures() {
        let report = mixedReport()
        XCTAssertTrue(report.hasFailures)
        XCTAssertTrue(report.hasImportedData)
        XCTAssertEqual(report.profilesCreated, 1)
        XCTAssertEqual(report.profiles[0].rows.filter(\.failed).map(\.category), [.history, .passwords])
        guard case .imported(let imported, let skipped) = report.profiles[0].rows[2].outcome else {
            return XCTFail("Successful cookies must keep their counts alongside failed categories")
        }
        XCTAssertEqual(imported, 1517)
        XCTAssertEqual(skipped, 878)
    }

    @MainActor
    func testHeadingsDistinguishPartialSuccessFailureAndNoNewData() {
        func title(_ report: BrowserImportReport) -> String {
            BrowserImportResults(report: report, finishTitle: "Done", onBack: {}, onFinish: {}).title
        }
        var report = BrowserImportReport(source: "Arc")
        XCTAssertEqual(title(report), "No new data imported")
        report.rows = [.init(.history, .imported(0, skipped: 42))]
        XCTAssertEqual(title(report), "No new data imported")
        report.failure = "The workspace couldn’t be saved."
        XCTAssertEqual(title(report), "Import couldn’t be completed")
        XCTAssertEqual(title(mixedReport()), "Import finished with issues")
        report.failure = nil
        report.rows = [.init(.history, .imported(42, skipped: 0))]
        XCTAssertEqual(title(report), "Import complete")
    }

    @MainActor
    func testFullWidthResultsFitTheSheetAndKeepKeyboardActionsAvailable() async throws {
        var back = 0, done = 0
        let view = BrowserImportResults(
            report: mixedReport(), finishTitle: "Done", onBack: { back += 1 }, onFinish: { done += 1 })
        let (window, host) = mount(view)
        defer { window.contentView = nil; window.close() }
        try await render(host, name: "mixed")
        window.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(80))
        for (characters, code) in [("\u{1b}", UInt16(53)), ("\r", UInt16(36))] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
                    keyCode: code))
            NSApplication.shared.sendEvent(event)
        }
        XCTAssertEqual(back, 1)
        XCTAssertEqual(done, 1)
    }

    @MainActor
    func testLongAndMultipleProfileResultsScrollInsteadOfGrowingTheSheet() async throws {
        var many = mixedReport()
        many.profiles = (1...12).map { index in
            .init(
                id: "\(index)", name: "A long source profile name for team \(index)",
                rows: mixedReport().profiles[0].rows)
        }
        var success = BrowserImportReport(source: "Firefox")
        success.rows = [.init(.bookmarks, .imported(1, skipped: 0)), .init(.history, .imported(24563, skipped: 7))]
        var failure = BrowserImportReport(source: "Arc")
        failure.failure = "Aven couldn’t save the workspace. The imported data hasn’t been applied."
        for (name, report) in [("many-profiles", many), ("complete", success), ("failed", failure)] {
            let (window, host) = mount(
                BrowserImportResults(
                    report: report, finishTitle: "Continue Setup", onBack: {}, onFinish: {}))
            defer { window.contentView = nil; window.close() }
            try await render(host, name: name)
        }
    }

    private func mixedReport() -> BrowserImportReport {
        var report = BrowserImportReport(source: "Arc")
        report.profilesCreated = 1
        report.rows = [.init(.spaces, .organization(spaces: 4, tabs: 59, skipped: 0))]
        report.profiles = [
            .init(
                id: "Default", name: "Arc — Your Arc",
                rows: [
                    .init(.history, .failed("This file does not match a supported browser export.")),
                    .init(.passwords, .failed("This file does not match a supported browser export.")),
                    .init(.cookies, .imported(1517, skipped: 878)),
                ])
        ]
        return report
    }

    @MainActor
    private func mount(_ view: BrowserImportResults) -> (NSWindow, NSHostingView<some View>) {
        let host = NSHostingView(
            rootView: view.environment(\.colorScheme, .dark)
                .background(Color(red: 0.055, green: 0.075, blue: 0.095)))
        host.frame = NSRect(origin: .zero, size: OnboardingView.windowSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        return (window, host)
    }

    @MainActor
    private func render(_ host: NSView, name: String) async throws {
        try await Task.sleep(for: .milliseconds(80))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.bounds.size, OnboardingView.windowSize)
        let scroll = try XCTUnwrap(descendants(host).compactMap { $0 as? NSScrollView }.first)
        XCTAssertLessThan(scroll.bounds.height, host.bounds.height, "The heading and actions stay outside scrolling")
        if name == "many-profiles" {
            XCTAssertGreaterThan(try XCTUnwrap(scroll.documentView).bounds.height, scroll.contentView.bounds.height)
        }
        if let output = ProcessInfo.processInfo.environment["AVEN_IMPORT_RESULTS_RENDERS"] {
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let directory = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                to: directory.appendingPathComponent("\(name).png"))
        }
    }

    @MainActor
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
}
