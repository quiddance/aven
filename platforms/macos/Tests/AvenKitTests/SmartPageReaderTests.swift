import AvenCore
import XCTest
@testable import AvenKit

final class SmartPageReaderTests: XCTestCase {
    @MainActor
    func testReaderReturnsTheRequestedProfilesSnapshotAndClosesItsHiddenPage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        engine.deferred = true
        let profile = store.space.profileID
        let address = try XCTUnwrap(URL(string: "https://github.com/search?q=fixture"))
        let task = Task {
            try await store.smartPages.read(
                url: address, profile: profile, accepts: { $0 == address }, valid: { true })
        }
        defer { task.cancel() }
        for _ in 0..<20 where engine.pending == nil { await Task.yield() }
        let page = try XCTUnwrap(engine.page), callback = try XCTUnwrap(engine.pending)
        XCTAssertNotNil(UUID(uuidString: page.identifier), "Chromium accepts UUID page identifiers only")
        page.essentialSnapshot = """
            {"url":"https://github.com/search?q=fixture","title":"Your work","signedOut":false,
             "signedIn":true,"account":"github.com:fixture","items":[
                {"url":"https://github.com/example/project/pull/1","title":"Review change","detail":""}]}
            """
        callback(page, nil)
        let snapshot = try await task.value
        XCTAssertEqual(engine.createdProfiles, [profile.uuidString])
        XCTAssertEqual(snapshot.url, address)
        XCTAssertEqual(snapshot.items.map(\.title), ["Review change"])
        XCTAssertEqual(page.essentialExtractions, 1)
        XCTAssertFalse(page.visible)
        XCTAssertTrue(engine.closed.contains(page.identifier))
    }

    @MainActor
    func testReaderUsesTheExplicitProfileAndClosesItsHiddenPageAsSoonAsAccessIsRevoked() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TestEngine(),
            store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let profile = store.space.profileID, address = URL(string: "https://github.com/search?q=fixture")!
        let task = Task {
            try await store.smartPages.read(
                url: address, profile: profile, accepts: { $0 == address }, valid: { true })
        }
        for _ in 0..<20 where engine.page == nil { await Task.yield() }
        let page = try XCTUnwrap(engine.page)
        XCTAssertNotNil(UUID(uuidString: page.identifier), "Chromium accepts UUID page identifiers only")
        XCTAssertEqual(engine.createdProfiles, [profile.uuidString])
        XCTAssertEqual(page.committedURL, address)
        XCTAssertFalse(page.visible)
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        XCTAssertTrue(page.accessLocked)
        XCTAssertTrue(engine.closed.contains(page.identifier))
        task.cancel()
        do { _ = try await task.value; XCTFail("Revoked page returned data") } catch {}
    }

    @MainActor
    func testLatePageCreationAfterCancellationIsClosedEvenIfTheCallerStillAllowsAccess() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TestEngine(),
            store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        engine.deferred = true
        let address = URL(string: "https://github.com/search?q=fixture")!
        let task = Task {
            try await store.smartPages.read(
                url: address, profile: store.space.profileID, accepts: { $0 == address }, valid: { true })
        }
        for _ in 0..<20 where engine.pending == nil { await Task.yield() }
        let callback = try XCTUnwrap(engine.pending), page = try XCTUnwrap(engine.page)
        task.cancel()
        do { _ = try await task.value; XCTFail("Canceled creation returned data") } catch {}
        callback(page, nil)
        XCTAssertTrue(engine.closed.contains(page.identifier))
        XCTAssertNil(page.committedURL)
    }
}
