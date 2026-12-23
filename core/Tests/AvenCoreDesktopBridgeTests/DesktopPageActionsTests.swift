import AvenCore
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPageActionsTests: XCTestCase {
    func testMediaDismissalWaitsForPauseAndResetsOnReplayOrEnd() {
        let waiting = desktopMediaDismissal(0, 1, 1, 1)
        XCTAssertNotEqual(waiting, 0)
        XCTAssertEqual(desktopMediaDismissal(waiting, 1, 1, 0), waiting)
        let paused = desktopMediaDismissal(waiting, 1, 0, 0)
        XCTAssertNotEqual(paused, 0)
        XCTAssertEqual(desktopMediaDismissal(0, 1, 0, 1), paused)
        XCTAssertEqual(desktopMediaDismissal(paused, 1, 0, 0), paused)
        XCTAssertEqual(desktopMediaDismissal(paused, 1, 1, 0), 0)
        XCTAssertEqual(desktopMediaDismissal(waiting, 0, 1, 0), 0)
        XCTAssertEqual(desktopMediaDismissal(paused, 0, 0, 0), 0)
        XCTAssertEqual(desktopMediaDismissal(0, 0, 0, 1), 0)
    }

    private final class Presentation {
        var title = ""
        var detail = ""
        var symbol = ""
        var inspect = false
        var insecure = false
    }

    private func project(_ address: String, _ state: PageSecurity, certificate: Bool = false) -> Presentation {
        let result = Presentation()
        visitDesktopPageActionPresentation(
            address, Int32(state.rawValue), 1.125, certificate ? 1 : 0, Unmanaged.passUnretained(result).toOpaque()
        ) { context, title, detail, symbol, percent, insecure, inspect in
            guard let context else { return }
            let result = Unmanaged<Presentation>.fromOpaque(context).takeUnretainedValue()
            XCTAssertEqual(percent, 113)
            result.title = String(cString: title)
            result.detail = String(cString: detail)
            result.symbol = String(cString: symbol)
            result.inspect = inspect == 1
            result.insecure = insecure == 1
        }
        return result
    }

    func testConnectionVerdictAndCertificateAreIndependent() {
        let https = "https://example.test"
        let secure = project(https, .secure)
        XCTAssertEqual(secure.symbol, "connection.secure")
        XCTAssertEqual(secure.title, "Connection is secure")
        XCTAssertTrue(secure.detail.contains("encrypted"))
        XCTAssertFalse(secure.inspect)
        for state in [PageSecurity.unknown, .warning, .secure, .dangerous] {
            XCTAssertTrue(project(https, state, certificate: true).inspect)
        }
        XCTAssertEqual(project(https, .warning).symbol, "exclamationmark.triangle")
        XCTAssertEqual(project(https, .unknown).symbol, "info.circle")
        let internalPage = project("chrome://settings/", .unknown, certificate: true)
        XCTAssertEqual(internalPage.symbol, "info.circle")
        XCTAssertEqual(internalPage.title, "Aven internal page")
        XCTAssertFalse(internalPage.inspect)
        for state in [PageSecurity.unknown, .warning, .dangerous] {
            let http = project("http://example.test", state, certificate: true)
            XCTAssertTrue(http.insecure)
            XCTAssertFalse(http.inspect)
            XCTAssertTrue(http.detail.contains("sensitive"))
            XCTAssertEqual(http.symbol, state == .dangerous ? "exclamationmark.triangle.fill" : "connection.insecure")
        }
        XCTAssertEqual(project(https, .dangerous).title, "Connection is dangerous")
    }

    func testRejectsInvalidEvidence() {
        XCTAssertEqual(project("http://example.test", .secure).symbol, "")
        XCTAssertEqual(project("chrome://settings/", .secure).symbol, "")
        XCTAssertEqual(project("https://user:secret@example.test", .secure).symbol, "")
        XCTAssertEqual(project("", .warning).symbol, "")
        var page = PageActionPresentation()
        page.tabURL = URL(string: "http://example.test")
        page.security = .secure
        XCTAssertEqual(page.connection.symbol, "connection.insecure")
        XCTAssertEqual(page.connection.title, "Connection is not secure")
    }

    func testLocalInformationIsReadOnly() {
        let local = project("file:///Users/me/report.pdf", .unknown, certificate: true)
        XCTAssertEqual(local.title, "Local file")
        XCTAssertEqual(local.symbol, "info.circle")
        XCTAssertFalse(local.inspect)
        XCTAssertEqual(project("file://server/document", .unknown).title, "")
        XCTAssertEqual(project("file:///report.pdf", .secure).title, "")
    }

    func testAddressModes() {
        func display(_ address: String, full: Bool = false) -> String? {
            guard let value = desktopDisplayAddress(address, full ? 1 : 0) else { return nil }
            defer { disposeString(value) }
            return String(cString: value)
        }
        let full = "https://example.test/path?q=%20#frag"
        XCTAssertEqual(display(full), "example.test")
        XCTAssertEqual(display(full, full: true), full)
        XCTAssertEqual(display("about:blank"), "about:blank")
        XCTAssertEqual(display("file:///example"), "file:///example")
        XCTAssertNil(display(""))
        XCTAssertNil(display("https://user:secret@example.test", full: true))
    }
}
