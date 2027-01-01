import Foundation
import XCTest
@testable import AvenCore

final class FolioLiveWireTests: XCTestCase {
    func testClaimHintIsOptionalAndIndependentOfRevision() throws {
        func decode(_ json: String) throws -> FolioLiveWire.Update {
            try JSONDecoder().decode(FolioLiveWire.Update.self, from: Data(json.utf8))
        }
        XCTAssertNil(try decode(#"{"revision":7}"#).claimsChanged)
        let update = try decode(#"{"revision":7,"claimsChanged":true}"#)
        XCTAssertEqual(update.revision, 7)
        XCTAssertEqual(update.claimsChanged, true)
        XCTAssertThrowsError(try decode(#"{"revision":7,"claimsChanged":"true"}"#))
    }

    func testOnlyConfiguredOriginCarriesFrames() throws {
        func endpoint(_ url: String, loopback: Bool = false) throws -> URL? {
            FolioLiveWire.endpoint(try XCTUnwrap(URL(string: url)), loopback: loopback)
        }
        XCTAssertEqual(try endpoint("https://owner.example")?.absoluteString, "wss://owner.example/v1/folio-publish")
        XCTAssertEqual(
            try endpoint("http://127.0.0.1:29480", loopback: true)?.absoluteString,
            "ws://127.0.0.1:29480/v1/folio-publish")
        XCTAssertNil(try endpoint("http://127.0.0.1:29480"))
        for value in [
            "http://owner.example", "https://user@owner.example", "https://owner.example/?token=x",
            "https://owner.example/#key", "https://owner.example/path",
        ] {
            XCTAssertNil(try endpoint(value, loopback: true))
        }
    }

    func testLeaseAndSealedFrames() throws {
        let legacy = try JSONDecoder().decode(
            FolioLiveWire.Lease.self, from: Data(#"{"revision":1,"token":"test"}"#.utf8))
        XCTAssertNil(legacy.socket)
        XCTAssertEqual(legacy.cursorInterval, .milliseconds(65))
        let lease = try JSONDecoder().decode(
            FolioLiveWire.Lease.self, from: Data(#"{"revision":2,"token":"test","socket":1}"#.utf8))
        XCTAssertEqual(lease.socket, 1)
        XCTAssertEqual(lease.cursorInterval, .milliseconds(33))
        let captured = ContinuousClock.now
        XCTAssertEqual(FolioLiveWire.deadline(from: captured), captured.advanced(by: .seconds(1)))
        XCTAssertEqual(try lease.hello(), #"{"token":"test"}"#)
        for (kind, tag, limit) in [(FolioLiveWire.cursor, UInt8(1), 512), (.preview, 2, 131072)] {
            let sealed = Data(repeating: 42, count: limit)
            XCTAssertEqual(kind.frame(sealed: sealed), Data([tag]) + sealed)
            XCTAssertNil(kind.frame(sealed: sealed + Data([0])))
            XCTAssertNil(kind.frame(sealed: Data(repeating: 0, count: 28)))
        }
    }
}

final class FolioOnlineTests: XCTestCase {
    func testBoundedOtherPeople() throws {
        let roster = try XCTUnwrap(FolioOnline.parse(#"{"online":[0,32,255],"others":2}"#))
        XCTAssertEqual(roster.count, 5)
        XCTAssertEqual(FolioOnline.animal(255), "🦦")
        XCTAssertEqual(FolioOnline.animal(0), FolioOnline.animal(32))
        XCTAssertNotEqual(FolioOnline.color(0), FolioOnline.color(32))
        XCTAssertEqual(FolioOnline.parse(#"{"online":[],"others":0}"#)?.count, 0)
        for invalid in [
            #"{"online":[0],"others":2}"#, #"{"online":[0,1,2,3],"others":0}"#,
            #"{"online":[256],"others":0}"#, #"{"online":[0],"others":-1}"#,
            #"{"online":[0,1,2],"others":4097}"#, String(repeating: " ", count: 129),
        ] {
            XCTAssertNil(FolioOnline.parse(invalid))
        }
    }
}
