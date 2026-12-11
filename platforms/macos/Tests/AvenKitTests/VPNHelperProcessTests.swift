import Darwin
import XCTest

@testable import AvenKit

final class VPNHelperProcessTests: XCTestCase {
    private let configuration = VPNHelperConfiguration(
        gateway: "https://vpn.invalid", protocol: "anyconnect", disableUDP: false)
    private var fixture: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("vpn_helper_fixture.py").path
    }

    private func start(_ mode: String = "normal", sentinel: Int32? = nil) async throws -> VPNHelperProcess {
        try await VPNHelperProcess(
            executable: URL(fileURLWithPath: "/usr/bin/python3"),
            arguments: [fixture, mode] + (sentinel.map { [String($0)] } ?? []),
            space: UUID(), generation: 21,
            configuration: VPNHelperConfiguration(
                gateway: configuration.gateway, protocol: configuration.protocol, disableUDP: false,
                keepAlive: mode == "keep-alive"))
    }

    private func read(_ handle: FileHandle, count: Int) throws -> Data {
        var result = Data()
        while result.count < count {
            guard let data = try handle.read(upToCount: count - result.count), !data.isEmpty else {
                throw VPNHelperFailure.retired
            }
            result += data
        }
        return result
    }

    private func receiveFixture(_ handle: FileHandle) throws {
        let prefix = try read(handle, count: 4)
        let count = prefix.reduce(0) { ($0 << 8) | Int($1) }
        XCTAssertLessThan(count, 4096)
        let response = try JSONSerialization.jsonObject(with: read(handle, count: count)) as? [String: String]
        XCTAssertEqual(response, ["local": "10.11.12.13:12345"])
        XCTAssertEqual(try read(handle, count: 12), Data("fixture-data".utf8))
    }

    func testChallengesAreNeverClassifiedAsSavedPasswords() {
        func form(_ label: String) -> VPNAuthenticationForm {
            VPNAuthenticationForm(
                gateway: "https://vpn.invalid", message: nil, error: nil,
                fields: [
                    .init(name: "username", label: "Username", secret: false, choices: nil, value: nil),
                    .init(name: "password", label: label, secret: true, choices: nil, value: nil),
                ])
        }
        XCTAssertEqual(form("Password").loginFields(afterCredentialAttempt: false)?.password, "password")
        XCTAssertNil(form("Password").loginFields(afterCredentialAttempt: true))
        for label in ["One-time password", "Verification code", "OTP", "Token", "Одноразовый пароль"] {
            XCTAssertNil(form(label).loginFields(afterCredentialAttempt: false))
        }
    }

    func testKeepAliveReachesTheHelperOnlyWhenEnabled() async throws {
        let helper = try await start("keep-alive")
        defer { helper.stop() }
        var events = helper.events.makeAsyncIterator()
        let event = try await events.next()
        XCTAssertEqual(event?.kind, .transportReady)
        helper.stop()
        await helper.waitUntilStopped()
    }

    func testResolverUsesTheHelpersDataCapability() async throws {
        let helper = try await start()
        defer { helper.stop() }
        var events = helper.events.makeAsyncIterator()
        _ = try await events.next()
        let addresses = try await helper.resolve("internal.invalid")
        XCTAssertEqual(addresses, ["10.11.12.14", "fd00::14"])
        helper.stop()
        await helper.waitUntilStopped()
    }

    func testSpawnDropsUnrelatedDescriptorsAndConcurrentFlowsTransferOnlyDataCapabilities() async throws {
        let sentinel = fcntl(STDERR_FILENO, F_DUPFD, 30)
        XCTAssertGreaterThanOrEqual(sentinel, 30)
        defer { Darwin.close(sentinel) }
        let helper = try await start(sentinel: sentinel)
        defer { helper.stop() }
        var events = helper.events.makeAsyncIterator()
        let ready = try await events.next()
        XCTAssertEqual(ready?.kind, .transportReady)
        XCTAssertEqual(ready?.addresses, ["10.11.12.13", "fd00::1"])
        let handles = try await withThrowingTaskGroup(of: FileHandle.self) { group in
            for _ in 0..<8 {
                group.addTask { try await helper.openFlow(operation: "tcp", endpoint: "192.0.2.1:443") }
            }
            var result: [FileHandle] = []
            for try await handle in group { result.append(handle) }
            return result
        }
        for handle in handles { try receiveFixture(handle) }
        helper.stop()
        await helper.waitUntilStopped()
        for handle in handles {
            XCTAssertTrue(try handle.read(upToCount: 1)?.isEmpty ?? true)
            try handle.close()
        }
        do {
            _ = try await helper.openFlow(operation: "tcp", endpoint: "192.0.2.1:443")
            XCTFail("Retired helper accepted a new flow")
        } catch {}
    }

    func testAuthenticationIsCorrelatedAndFlowsStayUnavailableBeforeTransportReady() async throws {
        let helper = try await start("authentication")
        defer { helper.stop() }
        var events = helper.events.makeAsyncIterator()
        let form = try await events.next()
        XCTAssertEqual(form?.kind, .authenticate)
        XCTAssertEqual(form?.form?.fields.first?.name, "password")
        do {
            _ = try await helper.openFlow(operation: "tcp", endpoint: "192.0.2.1:443")
            XCTFail("Authentication is not a ready transport")
        } catch {}
        do {
            try await helper.answer(id: 2, accepted: true, values: ["password": "dummy"])
            XCTFail("Wrong authentication ticket was accepted")
        } catch {}
        try await helper.answer(id: 1, accepted: true, values: ["password": "dummy"])
        let ready = try await events.next()
        XCTAssertEqual(ready?.kind, .transportReady)
        let handle = try await helper.openFlow(operation: "tcp", endpoint: "192.0.2.1:443")
        defer { try? handle.close() }
        try receiveFixture(handle)
    }

    func testMalformedAndStaleStatusRetireTheHelper() async throws {
        for mode in ["stale", "oversize", "utf8", "invalid-address"] {
            let helper = try await start(mode)
            var events = helper.events.makeAsyncIterator()
            do {
                _ = try await events.next()
                XCTFail("Invalid helper status was accepted: \(mode)")
            } catch {}
            helper.stop()
            await helper.waitUntilStopped()
        }
    }

    func testInvalidConfigurationIsRejectedWithoutSpawning() async throws {
        do {
            _ = try await VPNHelperProcess(
                executable: URL(fileURLWithPath: "/not-an-executable"), space: UUID(), generation: 21,
                configuration: VPNHelperConfiguration(
                    gateway: "http://vpn.invalid", protocol: "anyconnect", disableUDP: false))
            XCTFail("Invalid setup was accepted")
        } catch VPNHelperFailure.invalidMessage {}
    }

    func testStopReapsAHelperThatIgnoresGracefulTermination() async throws {
        let helper = try await start("ignore-termination")
        var events = helper.events.makeAsyncIterator()
        let ready = try await events.next()
        XCTAssertEqual(ready?.kind, .transportReady)
        helper.stop()
        await helper.waitUntilStopped()
        let ended = try await events.next()
        XCTAssertNil(ended)
    }
}
