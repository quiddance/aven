import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class BrowserUpdateProtocolTests: XCTestCase {
    private final class Result {
        var calls = 0
        var kind: Int32 = -1
        var version = "", notes = "", error = ""
        var size: Int64 = 0
        var expires = 0.0
    }

    private let sink: DesktopBrowserUpdateSink = { context, kind, version, notes, size, expires, error in
        guard let context else { return }
        let result = Unmanaged<Result>.fromOpaque(context).takeUnretainedValue()
        result.calls += 1
        result.kind = kind
        result.version = version.map(String.init(cString:)) ?? ""
        result.notes = notes.map(String.init(cString:)) ?? ""
        result.error = error.map(String.init(cString:)) ?? ""
        result.size = size
        result.expires = expires
    }

    private func parse(_ json: String, expected: String = "") -> (Int32, Result) {
        let result = Result()
        let bytes = Array(json.utf8)
        let status = bytes.withUnsafeBufferPointer { bytes in
            expected.withCString { expected in
                parseDesktopBrowserUpdateEvent(
                    bytes.baseAddress, bytes.count, expected,
                    Unmanaged.passUnretained(result).toOpaque(), sink)
            }
        }
        return (status, result)
    }

    func testCurrentAndAvailableUseExistingSharedProtocol() {
        let current = parse(#"{"type":"current"}"#)
        XCTAssertEqual(current.0, 0)
        XCTAssertEqual(current.1.calls, 1)
        XCTAssertEqual(current.1.kind, 1)
        let available = parse(#"{"type":"available","version":"1.2.3","notes":"Fixes\nПривет","size":1024}"#)
        XCTAssertEqual(available.0, 0)
        XCTAssertEqual(available.1.kind, 2)
        XCTAssertEqual(available.1.version, "1.2.3")
        XCTAssertEqual(available.1.notes, "Fixes\nПривет")
        XCTAssertEqual(available.1.size, 1024)
    }

    func testPreparedReleaseMustMatchOfferAndRemainUnexpired() {
        let expires = Int(Date().addingTimeInterval(3600).timeIntervalSince1970)
        let json = "{\"type\":\"ready\",\"version\":\"1.2.3\",\"notes\":\"Changes\",\"expiresAt\":\(expires)}"
        let ready = parse(json, expected: "1.2.3")
        XCTAssertEqual(ready.0, 0)
        XCTAssertEqual(ready.1.kind, 3)
        XCTAssertEqual(ready.1.expires, Double(expires))
        let changed = parse(json, expected: "1.2.4")
        XCTAssertEqual(changed.0, WorkspaceStatus.invalid.rawValue)
        XCTAssertEqual(changed.1.kind, 0)
        XCTAssertFalse(changed.1.error.isEmpty)
        let expired = parse(#"{"type":"ready","version":"1.2.3","notes":"","expiresAt":1}"#, expected: "1.2.3")
        XCTAssertEqual(expired.0, WorkspaceStatus.invalid.rawValue)
        XCTAssertEqual(expired.1.kind, 0)
        let missingExpiry = parse(#"{"type":"ready","version":"1.2.3","notes":""}"#, expected: "1.2.3")
        XCTAssertEqual(missingExpiry.0, WorkspaceStatus.invalid.rawValue)
    }

    func testMalformedAndHelperErrorsCannotBecomeInstallable() {
        for json in ["not json", #"{"type":"unknown"}"#, #"{"type":"error","message":"Signature refused"}"#] {
            let result = parse(json)
            XCTAssertEqual(result.0, WorkspaceStatus.invalid.rawValue)
            XCTAssertEqual(result.1.calls, 1)
            XCTAssertEqual(result.1.kind, 0)
            XCTAssertFalse(result.1.error.isEmpty)
        }
        for version in ["01.2.3", "1.2", "a.b.c", "4294967296.0.0"] {
            XCTAssertEqual(
                parse("{\"type\":\"available\",\"version\":\"\(version)\",\"size\":1}").0,
                WorkspaceStatus.invalid.rawValue)
        }
        XCTAssertEqual(
            parse(#"{"type":"available","version":"1.2.3","size":-1}"#).0,
            WorkspaceStatus.invalid.rawValue)
        XCTAssertEqual(
            parse(#"{"type":"available","version":"1.2.3","size":4294967297}"#).0,
            WorkspaceStatus.invalid.rawValue)
    }

    func testInputBoundsAndNullSinkDoNotPublishPartialResults() {
        XCTAssertEqual(parse(String(repeating: "x", count: 131_073)).1.calls, 0)
        let result = Result()
        let context = Unmanaged.passUnretained(result).toOpaque()
        XCTAssertEqual(parseDesktopBrowserUpdateEvent(nil, 1, nil, context, sink), WorkspaceStatus.invalid.rawValue)
        XCTAssertEqual(result.calls, 0)
        let bytes = Array(#"{"type":"current"}"#.utf8)
        bytes.withUnsafeBufferPointer {
            XCTAssertEqual(
                parseDesktopBrowserUpdateEvent($0.baseAddress, $0.count, nil, context, nil),
                WorkspaceStatus.invalid.rawValue)
        }
    }
}
