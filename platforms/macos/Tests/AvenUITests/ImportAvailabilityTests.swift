import AvenCore
import XCTest

@testable import AvenUI

final class ImportAvailabilityTests: XCTestCase {
    func testUnavailableMessagesIdentifyTheSourceAndGiveAFileFallback() {
        let reasons: [BrowserImportIssue] = [
            .missingFolder, .unsupportedLayout, .noData, .accessDenied, .linked, .oversized, .tooManyProfiles,
            .unreadable,
        ]
        XCTAssertTrue(ImportBrowser.dia.unavailableMessage(.unreadableExport).contains("Change Dia Export"))
        let messages = reasons.map(ImportBrowser.brave.unavailableMessage)
        XCTAssertEqual(Set(messages).count, reasons.count)
        for message in messages {
            XCTAssertTrue(message.contains("Brave"))
            XCTAssertTrue(message.contains("More Options → Import from Files"))
        }
        XCTAssertTrue(ImportBrowser.chrome.unavailableMessage(.accessDenied).contains("Privacy & Security"))
    }
}
