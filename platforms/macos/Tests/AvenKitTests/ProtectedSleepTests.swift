import AvenCore
import XCTest

@testable import AvenKit

@MainActor
final class ProtectedSleepTests: XCTestCase {
    private func eventually(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Sleep fixture did not complete")
    }

    func testSleepAcknowledgesOnlyAfterSealingAndDoesNotBlockTheMainActor() async throws {
        var continuation: CheckedContinuation<Void, Never>?
        var replies = [Bool]()
        let request = SleepAcknowledgement(
            wait: {
                await withCheckedContinuation { continuation = $0 }
            }, acknowledge: { replies.append($0) })
        try await eventually { continuation != nil }
        XCTAssertTrue(replies.isEmpty)
        try XCTUnwrap(continuation).resume()
        try await eventually { !replies.isEmpty }
        request.finish(expired: true)
        XCTAssertEqual(replies, [false])
    }

    func testDeadlineAcknowledgesOnceWithoutClaimingACompletedSeal() async throws {
        var continuation: CheckedContinuation<Void, Never>?
        var replies = [Bool]()
        let request = SleepAcknowledgement(
            timeout: .milliseconds(30),
            wait: {
                await withCheckedContinuation { continuation = $0 }
            }, acknowledge: { replies.append($0) })
        try await eventually { continuation != nil }
        try await eventually { !replies.isEmpty }
        XCTAssertEqual(replies, [true])
        try XCTUnwrap(continuation).resume()
        for _ in 0..<10 { await Task.yield() }
        request.finish(expired: false)
        XCTAssertEqual(replies, [true])
    }

    func testStopBeforeWorkerStartsAcknowledgesOnceAndDoesNotStartNewWork() async {
        var started = false
        var replies = [Bool]()
        let request = SleepAcknowledgement(wait: { started = true }, acknowledge: { replies.append($0) })
        request.finish(expired: false)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertFalse(started)
        XCTAssertEqual(replies, [false])
    }

    func testSleepWaitIncludesPendingProtectionChangesAndSealingTasks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let id = UUID()
        store.protectionChanges.insert(id)
        var finished = false
        let waiter = Task {
            await store.waitForProtectedStorage(); finished = true
        }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(finished)
        store.protectionChanges.remove(id)
        store.storageSealingTasks[id] = Task {}
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(finished)
        store.storageSealingTasks[id] = nil
        await waiter.value
        XCTAssertTrue(finished)
    }

    func testSleepPreventsAuthenticationUntilWakeAndDoesNotRestoreAGrant() async {
        let access = PrivateSpaces(deviceAvailable: { true })
        var space = AvenSpace(name: "Synthetic", profileID: UUID())
        let protection = SpaceProtectionSettings(method: .password, storageVersion: 2)
        space.protection = protection
        access.systemWillSleep()
        var attempted = false
        let denied = await access.unlock(
            space, secret: "123456",
            preparing: { _ in
                attempted = true; return protection
            })
        XCTAssertFalse(denied)
        XCTAssertFalse(attempted)
        access.systemDidWake()
        XCTAssertFalse(access.isUnlocked(space))
        let opened = await access.unlock(space, secret: "123456", preparing: { _ in protection })
        XCTAssertTrue(opened)
        access.systemWillSleep()
        XCTAssertFalse(access.isUnlocked(space))
        access.systemDidWake()
        XCTAssertFalse(access.isUnlocked(space))
    }

    func testSleepCancelsPendingAuthenticationAndRejectsLateResultsAfterWake() async throws {
        let access = PrivateSpaces(deviceAvailable: { true })
        var space = AvenSpace(name: "Synthetic", profileID: UUID())
        let protection = SpaceProtectionSettings(method: .password, storageVersion: 2)
        space.protection = protection
        var continuation: CheckedContinuation<Void, Never>?
        let attempt = Task {
            await access.unlock(
                space, secret: "123456",
                preparing: { _ in
                    await withCheckedContinuation { continuation = $0 }
                    return protection
                })
        }
        try await eventually { continuation != nil }
        access.systemWillSleep()
        access.systemDidWake()
        try XCTUnwrap(continuation).resume()
        let result = await attempt.value
        XCTAssertFalse(result)
        XCTAssertFalse(access.isUnlocked(space))
        XCTAssertNil(access.pendingSpace)
    }
}
