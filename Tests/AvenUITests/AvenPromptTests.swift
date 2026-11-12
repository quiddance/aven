import AppKit
import XCTest

@testable import AvenUI

final class AvenPromptTests: XCTestCase {
    func testQuitWarningDefaultsOnAndKeepsBrowserWideOptOut() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(QuitWarning.isEnabled(in: defaults))

        defaults.set(false, forKey: QuitWarning.key)
        let reopenedDefaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertFalse(QuitWarning.isEnabled(in: reopenedDefaults))
    }

    @MainActor
    func testAlternateActionRunsAfterCancellingThePrimaryAction() async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 400),
            styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        defer { window.close() }

        var cancelledPrimary = false
        let choseAlternate = expectation(description: "Alternate action")
        let prompt = AvenPrompt(
            title: "Quit Aven?", message: "Test message.", accept: "Quit Aven",
            alternate: (
                "Close Current Tab",
                {
                    XCTAssertTrue(cancelledPrimary)
                    XCTAssertNil(window.attachedSheet)
                    choseAlternate.fulfill()
                }
            ))
        let sheet = try XCTUnwrap(prompt.present(in: window) { cancelledPrimary = $0 == nil })
        window.endSheet(sheet, returnCode: .alertThirdButtonReturn)
        await fulfillment(of: [choseAlternate], timeout: 3)
    }

    @MainActor
    func testCancellationDetachesSheetAndRestoresParent() async throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 400),
            styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let delegate = PromptWindowDelegate()
        window.delegate = delegate
        window.center()
        window.orderFront(nil)
        defer { window.close() }
        let view = try XCTUnwrap(window.contentView)
        let originalSubviews = view.subviews.count
        let prompt = AvenPrompt(
            title: "Remove test item?", message: "Test message.", accept: "Remove", destructive: true)
        let cancelled = expectation(description: "Sheet cancellation")
        let sheet = try XCTUnwrap(
            prompt.present(in: window) { result in
                XCTAssertNil(result)
                cancelled.fulfill()
            })
        XCTAssertTrue(window.attachedSheet === sheet)
        XCTAssertEqual(view.subviews.count, originalSubviews + 1)

        var overlappingPromptCancelled = false
        XCTAssertNil(prompt.present(in: window) { overlappingPromptCancelled = $0 == nil })
        XCTAssertTrue(overlappingPromptCancelled)

        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(sheet.frame.midX, window.frame.midX, accuracy: 2)
        XCTAssertEqual(sheet.frame.midY, window.frame.midY, accuracy: 26)

        let escape = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: sheet.windowNumber,
                context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
            ))
        XCTAssertTrue(sheet.performKeyEquivalent(with: escape))
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(view.subviews.count, originalSubviews)
    }
}

@MainActor
private final class PromptWindowDelegate: NSObject, NSWindowDelegate {
    func window(_ window: NSWindow, willPositionSheet sheet: NSWindow, using rect: NSRect) -> NSRect {
        AvenPrompt.position(sheet, in: window, using: rect)
    }
}
