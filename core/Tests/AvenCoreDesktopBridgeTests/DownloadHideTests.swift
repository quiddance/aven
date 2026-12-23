import AvenCoreDesktopBridge
import Foundation
import XCTest

final class DownloadHideTests: XCTestCase {
    func testSessionOnlyHideRequiresATerminalTransfer() {
        let owner = openDesktopDownloads()
        defer { closeDesktopDownloads(owner) }
        let profile = UUID().uuidString
        #if os(Windows)
            let path = #"C:\Downloads\test.txt"#
        #else
            let path = "/Downloads/test.txt"
        #endif
        let hide: UInt32 = 1 << 6
        func update(_ state: Int32, flags: UInt32 = 0) -> Int32 {
            updateDesktopDownloads(owner, 1, profile, "test.txt", path, "", "text/plain", state, 0, 1, 0, flags)
        }
        func projectedFlags() -> UInt32 {
            var flags: UInt32 = 0
            visitDesktopDownloads(owner, profile, &flags) { context, _, _, _, _, _, _, _, _, flags, _ in
                context?.assumingMemoryBound(to: UInt32.self).pointee = flags
            }
            return flags
        }
        XCTAssertEqual(update(0, flags: hide), 0)
        XCTAssertEqual(update(0), 1)
        XCTAssertEqual(projectedFlags() & hide, 0)
        XCTAssertEqual(update(0, flags: 1), 1)
        XCTAssertEqual(projectedFlags() & hide, 0)
        XCTAssertEqual(update(2), 1)
        XCTAssertEqual(projectedFlags() & hide, hide)
    }
}
