#if canImport(CTessera)
    import AvenCore
    import Foundation
    import Testing
    @testable import AvenUI

    @Test func managedProviderInspectsWithoutCreatingStorage() async throws {
        let provider = TesseraProvider()
        guard provider.availability != .excluded else { return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let result = try await provider.perform(.inspect, in: root)
        #expect(result.canSetUp)
        let device = ManagedDevice(id: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE", rights: 7)
        let membership = try ManagedMembership(current: device, devices: [device], revision: 1, generation: 1)
        await #expect(throws: ManagedError.storage) {
            try await provider.perform(.renameCurrentDevice(membership, name: "Desk"), in: root)
        }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func managedProviderSeparatesPresenceAndVerifiedResults() throws {
        func decode(_ json: String, _ operation: ManagedOperation) throws -> ManagedSnapshot {
            try TesseraProvider.decode(Data(json.utf8), for: operation)
        }
        let saved = try decode(#"{"state":"saved"}"#, .inspect)
        #expect(!saved.canRecover)
        #expect(saved.canRefresh)
        let pending = #"{"state":"pendingRecovery"}"#
        #expect(throws: ManagedError.invalid) { try decode(pending, .inspect) }
        #expect(try decode(pending, .refresh).canRecover)
        let result =
            #"{"state":"connected","device":"a","revision":2,"generation":1,"rights":7,"devices":[{"id":"a","rights":7}],"capability":"plan","active":true,"currentDeviceName":"Desk"}"#
        #expect(throws: ManagedError.invalid) { try decode(result, .inspect) }
        #expect(throws: ManagedError.invalid) { try decode(result, .portal) }
        guard case .connected(let membership) = try decode(result, .refresh) else {
            Issue.record("Missing verified membership")
            return
        }
        #expect(membership.status == .entitled)
        #expect(membership.current.id == "a")
        #expect(membership.devices.count == 1)
        #expect(membership.revision == 2)
        #expect(membership.currentDeviceName == "Desk")
        let rename = ManagedOperation.renameCurrentDevice(membership, name: "Studio")
        #expect(throws: ManagedError.invalid) { try decode(result, rename) }
        let receipt = #"{"state":"renamed"}"#
        #expect(throws: ManagedError.invalid) { try decode(receipt, .refresh) }
        guard case .connected(let renamed) = try decode(receipt, rename) else {
            Issue.record("Missing rename receipt")
            return
        }
        #expect(renamed.currentDeviceName == "Studio")
        #expect(renamed.revision == membership.revision)
        #expect(renamed.status == membership.status)
        #expect(throws: ManagedError.invalid) { try decode(#"{"state":"connected"}"#, .refresh) }
        #expect(throws: ManagedError.invalid) { try decode(#"{"state":"unknown"}"#, .refresh) }
    }
#endif
