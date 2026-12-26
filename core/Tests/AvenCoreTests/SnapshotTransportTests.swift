import Foundation
import XCTest

@testable import AvenCore

final class SnapshotTransportTests: XCTestCase {
    private struct Storage: SnapshotStorage {
        let file: URL
    }

    @MainActor
    func testDifferentClientsSerializeTheSameWorkspace() async throws {
        let origin = try XCTUnwrap(URL(string: "https://viewer.test"))
        func client(_ file: URL) -> SnapshotTransport<Storage> {
            SnapshotTransport(base: origin, vault: Storage(file: file), accessible: { true }) { _, data in data }
        }
        let file = URL(fileURLWithPath: "/test/" + UUID().uuidString)
        let first = client(file)
        let second = client(file)
        let other = client(file.appendingPathExtension("other"))
        try first.lock()
        XCTAssertTrue(second.busy)
        XCTAssertThrowsError(try second.lock())
        try other.lock()
        other.unlock()
        XCTAssertTrue(second.busy)
        first.unlock()
        try second.lock()
        second.unlock()
        XCTAssertFalse(first.busy)
    }

    @MainActor
    func testAccessChangeDiscardsReplyAndPreventsNextSend() async throws {
        var enabled = true
        var sends = 0
        let transport = SnapshotTransport(
            base: try XCTUnwrap(URL(string: "https://viewer.test")),
            vault: Storage(file: URL(fileURLWithPath: "/test/" + UUID().uuidString)),
            accessible: { enabled }
        ) { operation, data in
            sends += 1
            XCTAssertEqual(operation, "read")
            let wire = try JSONDecoder().decode([String: String].self, from: data)
            XCTAssertEqual(wire, ["op": "read", "id": "expected"])
            enabled = false
            return Data()
        }
        for _ in 0..<2 {
            do {
                _ = try await transport.request("read", "expected", ["op": "other", "id": "other"])
                XCTFail("A locked workspace cannot return a snapshot")
            } catch SnapshotError.unavailable {}
        }
        XCTAssertEqual(sends, 1)
        XCTAssertThrowsError(try transport.lock())
    }

    func testCollectionURLsOnlyAcceptCanonicalSnapshotIDs() throws {
        let origin = try XCTUnwrap(URL(string: "https://viewer.test"))
        let id = Data(repeating: 0, count: 32).snapshotToken
        let url = CollectionDocument.viewerURL(id, origin: origin)
        XCTAssertEqual(CollectionDocument.collectionID(url, origin: origin), id)
        XCTAssertNil(CollectionDocument.collectionID(url, origin: nil))
        let alias = CollectionDocument.viewerURL(String(id.dropLast()) + "B", origin: origin)
        XCTAssertNil(CollectionDocument.collectionID(alias, origin: origin))
    }
}
