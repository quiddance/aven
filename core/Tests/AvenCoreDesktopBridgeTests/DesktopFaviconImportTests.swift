import AvenCoreDesktopBridge
import Foundation
import XCTest

final class DesktopFaviconImportTests: XCTestCase {
    private struct Fixture {
        var failLast = false
        var queries = [String]()
        var received = [String: Data]()
    }

    private func run(_ fixture: inout Fixture, gecko: Int32) -> Int32 {
        let query: DesktopFaviconQuery = { context, _, key, rows, append in
            guard let state = context?.assumingMemoryBound(to: Fixture.self) else { return 0 }
            guard let key else {
                let page = Array("https://example.test/a".utf8)
                page.withUnsafeBufferPointer { bytes in
                    if let start = bytes.baseAddress { append(rows, 17, start, Int32(bytes.count)) }
                }
                return 1
            }
            let address = String(cString: key)
            state.pointee.queries.append(address)
            if state.pointee.failLast && address.hasSuffix("/b") { return 0 }
            var byte: UInt8 = 42
            append(rows, 0, &byte, 1)
            return 1
        }
        let normalize: DesktopFaviconPNG = { _, raw, size, png, capacity in
            guard size == 1, raw.pointee == 42, capacity >= 1 else { return 0 }
            png.pointee = 23
            return 1
        }
        let receive: DesktopFaviconReceive = { context, address, png, size in
            guard let state = context?.assumingMemoryBound(to: Fixture.self) else { return 0 }
            state.pointee.received[String(cString: address)] = Data(bytes: png, count: Int(size))
            return 1
        }
        return "https://example.test/a".withCString { a in
            "https://example.test/b".withCString { b in
                let urls: [UnsafePointer<CChar>?] = [b, a, a]
                return urls.withUnsafeBufferPointer { input in
                    withUnsafeMutablePointer(to: &fixture) { context in
                        desktopReadBrowserFavicons(
                            gecko, input.baseAddress, Int32(input.count), context, query, normalize, receive)
                    }
                }
            }
        }
    }

    func testQueryFailureSuppressesEarlierIconsAndGeckoUsesPageIDs() {
        var failed = Fixture(failLast: true)
        XCTAssertEqual(run(&failed, gecko: 0), 0)
        XCTAssertEqual(failed.queries, ["https://example.test/a", "https://example.test/b"])
        XCTAssertTrue(failed.received.isEmpty)
        var gecko = Fixture()
        XCTAssertEqual(run(&gecko, gecko: 1), 1)
        XCTAssertEqual(gecko.queries, ["17"])
        XCTAssertEqual(gecko.received, ["https://example.test/a": Data([23])])
        var invalid = Fixture()
        XCTAssertEqual(run(&invalid, gecko: 2), 0)
        XCTAssertTrue(invalid.queries.isEmpty)
    }
}
