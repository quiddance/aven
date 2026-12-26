#if canImport(CTessera) && !AVEN_FOLIO_DISTRIBUTION
    import AvenCore
    import Foundation
    import Testing
    @testable import AvenUI

    #if AVEN_PAIRING_PREVIEW && DEBUG
        @Test @MainActor func managedProviderReadsPairingDetails() throws {
            let id = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE"
            let details = #"{"name":"Studio","model":"Mac mini","platform":"macOS"}"#
            let data = Data(#"{"id":"\#(id)","info":\#(details)}"#.utf8)
            guard case .approve(let target, let info) = TesseraPairingAttempt.notice(7, data) else {
                Issue.record("Missing approval details"); return
            }
            #expect(target == id && info?.model == "Mac mini")
            guard case .invalidCode = TesseraPairingAttempt.notice(8, Data()) else {
                Issue.record("Missing incorrect code prompt"); return
            }
            #expect(TesseraPairingAttempt.notice(8, data) == nil)
            #expect(TesseraPairingAttempt.notice(7, Data("{}".utf8)) == nil)
            #expect(TesseraPairingAttempt.notice(5, Data(id.utf8)) == nil)
            let result =
                #"{"state":"connected","identity":"\#(id)","head":"\#(id)","device":"self","revision":2,"generation":1,"rights":7,"devices":[{"id":"self","rights":7},{"id":"\#(id)","rights":4,"info":\#(details)}]}"#
            guard case .connected(let member) = try TesseraProvider.decode(Data(result.utf8), for: .refresh) else {
                Issue.record("Missing membership"); return
            }
            #expect(member.devices.last?.info == info)
            #expect(try TesseraProvider.managedRoot().lastPathComponent == "ManagedPairingPreview")
        }
        @Test func managedProviderLocalMacDescription() throws {
            let info = try TesseraProvider.macInfo()
            let valid = !info.name.isEmpty && !info.model.isEmpty && info.platform == "macOS"
            #expect(valid)
        }
    #endif
    @Test func managedProviderInspectsWithoutCreatingStorage() async throws {
        let provider = TesseraProvider()
        guard provider.availability != .excluded else { return }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let result = try await provider.perform(.inspect, in: root)
        #expect(result.canSetUp)
        let overview = try await provider.subscriptionOverview(in: root)
        switch overview {
        case .empty, .saved: break
        default: Issue.record("Missing storage must not create an account")
        }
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
            #"{"state":"connected","identity":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE","head":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAI","device":"a","revision":2,"generation":1,"rights":7,"devices":[{"id":"a","rights":7}],"capability":"plan","active":true,"currentDeviceName":"Desk"}"#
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

    @Test func managedProviderSeparatesBackupChecksFromTakeovers() throws {
        let file = URL(fileURLWithPath: "/synthetic.kit")
        let head = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAI"
        let preview =
            #"{"state":"recoveryPreview","revision":3,"generation":2,"deviceCount":1,"head":"\#(head)","canRecover":true}"#
        func decode(_ json: String, _ operation: ManagedOperation) throws -> ManagedSnapshot {
            try TesseraProvider.decode(Data(json.utf8), for: operation)
        }
        guard case .checkedKit(2, 3) = try decode(preview, .checkKit(file)) else {
            Issue.record("A backup check must never produce a takeover request")
            return
        }
        guard case .recoveryReview(let review) = try decode(preview, .previewRecovery(file)) else {
            Issue.record("Missing review")
            return
        }
        #expect(review.head == head)
        #expect(review.file == file)
        #expect(review.deviceCount == 1)
        let blocked = preview.replacingOccurrences(of: "true", with: "false")
        #expect(throws: ManagedError.conflict) { try decode(blocked, .previewRecovery(file)) }
        for invalid in ["", "not-a-head", String(repeating: "A", count: 43), String(repeating: "!", count: 43)] {
            #expect(throws: ManagedError.invalid) {
                try decode(preview.replacingOccurrences(of: head, with: invalid), .previewRecovery(file))
            }
        }
        let result = #"{"state":"recovered","generation":2,"revision":4}"#
        for op in [ManagedOperation.checkKit(file), .previewRecovery(file), .refresh] {
            #expect(throws: ManagedError.invalid) { try decode(result, op) }
        }
        for op in [ManagedOperation.confirmRecovery(review), .resumeRecovery(file)] {
            #expect(try decode(result, op).canRefresh)
            #expect(throws: ManagedError.invalid) { try decode(preview, op) }
        }
    }

    @Test func managedProviderBindsAdministrativeReceiptsToTheOperation() async throws {
        let id = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAE"
        let head = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAI"
        let current = ManagedDevice(id: id, rights: 7)
        let other = ManagedDevice(id: head, rights: 2)
        let membership = try ManagedMembership(
            current: current, devices: [current, other], revision: 2, generation: 1,
            checkpoint: ManagedCheckpoint(identity: id, head: head))
        let provider = TesseraProvider()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for (action, state) in [
            (ManagedChange.close, "closed"), (.permissions(other, rights: 4), "permissionsChanged"),
            (.remove(other), "revoked"),
        ] {
            let op = ManagedOperation.manage(membership, action)
            let receipt = Data(#"{"state":"\#(state)"}"#.utf8)
            let result = try TesseraProvider.decode(receipt, for: op)
            #expect(result.canRefresh == (state != "closed"))
            #expect(throws: ManagedError.invalid) {
                try TesseraProvider.decode(Data(#"{"state":"renamed"}"#.utf8), for: op)
            }
            if provider.availability != .excluded {
                await #expect(throws: ManagedError.storage) { try await provider.perform(op, in: root) }
            }
        }
        await #expect(throws: ManagedError.refused) {
            try await provider.perform(.manage(membership, .remove(current)), in: root)
        }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func managedProviderRejectsInvalidKitBeforeLocalSetup() async throws {
        let provider = TesseraProvider()
        guard provider.availability != .excluded else { return }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let root = folder.appendingPathComponent("unused")
        let file = folder.appendingPathComponent("invalid.kit")
        try Data("invalid synthetic kit".utf8).write(to: file)
        for op in [ManagedOperation.checkKit(file), .previewRecovery(file), .resumeRecovery(file)] {
            await #expect(throws: ManagedError.invalid) { try await provider.perform(op, in: root) }
        }
        let remote = try #require(URL(string: "https://identity.example/invalid.kit"))
        await #expect(throws: ManagedError.invalid) {
            try await provider.perform(.previewRecovery(remote), in: root)
        }
        #expect(!files.fileExists(atPath: root.path))
    }
#endif
