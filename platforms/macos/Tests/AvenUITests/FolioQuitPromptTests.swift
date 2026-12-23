import XCTest

@testable import AvenUI

final class FolioQuitPromptTests: XCTestCase {
    @MainActor
    func testFolioQuitAndRestartKeepCancelAsDefault() async {
        for restarting in [false, true] {
            let prompt = AvenPrompt.unsavedFolios(restarting ? 2 : 1, restarting: restarting)
            XCTAssertEqual(prompt.title, restarting ? "Couldn’t save 2 Folios" : "Couldn’t save a Folio")
            XCTAssertEqual(prompt.accept, restarting ? "Restart Anyway" : "Quit Anyway")
            XCTAssertTrue(prompt.destructive)
            XCTAssertEqual(prompt.cancel, "Cancel")
            var cancelled = false
            let sheet = prompt.presentChoice(in: nil, alternateTitle: "Retry") { result in
                if case .cancel = result { cancelled = true }
            }
            XCTAssertNil(sheet)
            XCTAssertTrue(cancelled)
        }
    }
}
