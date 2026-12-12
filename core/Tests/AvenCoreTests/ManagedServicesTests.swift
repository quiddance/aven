import Testing
import Foundation
@testable import AvenCore

@Test func standaloneManagedServicesNeverActivate() async throws {
    let provider = StandaloneProvider()
    #expect(provider.availability == .excluded)
    let url = URL(fileURLWithPath: "/must-not-be-created")
    for operation: ManagedOperation in [
        .inspect, .refresh, .checkout, .portal, .activateAndSave(url), .replaceKit(url), .previewRecovery(url),
        .checkKit(url), .resumeRecovery(url),
    ] {
        await #expect(throws: ManagedError.unsupported) {
            try await provider.perform(operation)
        }
    }
}

@Test func managedIdentityActionsFollowVerifiedState() throws {
    let current = ManagedDevice(id: "current", rights: 4)
    let admin = ManagedDevice(id: "other", rights: 3)
    let membership = try ManagedMembership(
        current: current, devices: [admin, current], revision: 2, generation: 1, service: "example", active: false)
    #expect(membership.devices == [current, admin])
    #expect(!membership.current.canManageBilling)
    #expect(!membership.current.canAdminister)
    #expect(membership.current.canUseServices)
    #expect(membership.status == .needsSubscription)
    for state: ManagedSnapshot in [.saved, .pending, .connected(membership)] {
        #expect(!state.canSetUp)
        #expect(!state.canRecover)
        #expect(state.canRefresh)
    }
    for state: ManagedSnapshot in [.pendingRecovery, .recoveryRequired] {
        #expect(!state.canSetUp)
        #expect(state.canRecover)
        #expect(state.canRefresh)
    }
    #expect(ManagedSnapshot.empty.canSetUp)
    #expect(ManagedSnapshot.empty.canRecover)
    #expect(!ManagedSnapshot.empty.canRefresh)
    #expect(!ManagedSnapshot.closed.canSetUp)
    #expect(!ManagedSnapshot.closed.canRecover)
    #expect(!ManagedSnapshot.closed.canRefresh)
}

@Test func managedIdentityRejectsAmbiguousMembership() throws {
    let admin = ManagedDevice(id: "one", rights: 7)
    let other = ManagedDevice(id: "two", rights: 1)
    for devices in [
        [], [other], [admin, admin], [ManagedDevice(id: "one", rights: 1)],
        [admin, ManagedDevice(id: "two", rights: 8)], [admin, ManagedDevice(id: "", rights: 0)],
    ] {
        #expect(throws: ManagedError.invalid) {
            try ManagedMembership(current: admin, devices: devices, revision: 2, generation: 1)
        }
    }
    #expect(throws: ManagedError.invalid) {
        try ManagedMembership(current: admin, devices: [admin], revision: 1, generation: 2)
    }
    #expect(throws: ManagedError.invalid) {
        try ManagedMembership(
            current: other, devices: [other], revision: 1, generation: 1, service: "plan", active: true)
    }
    #expect(throws: ManagedError.invalid) {
        try ManagedMembership(
            current: other, devices: [other], revision: 1, generation: 1,
            hostedPage: URL(string: "https://billing.stripe.com/"))
    }
    let noBilling = try ManagedMembership(current: other, devices: [other], revision: 1, generation: 1)
    #expect(noBilling.status == .unavailable)
    #expect(noBilling.current.canAdminister)
}

@Test func managedIdentityDeviceNameDoesNotChangePermissions() async throws {
    let current = ManagedDevice(id: "device", rights: 7)
    let membership = try ManagedMembership(
        current: current, devices: [current], revision: 3, generation: 2, service: "service", active: true)
    let newName = "Work laptop · თბილისი"
    let named = try membership.renamingCurrentDevice(to: newName)
    #expect(named.currentDeviceName == newName)
    #expect(membership.currentDeviceName.isEmpty)
    #expect(named.current == current)
    #expect(named.devices == membership.devices)
    #expect(named.revision == membership.revision)
    #expect(named.generation == membership.generation)
    #expect(named.status == .entitled)
    #expect(try named.renamingCurrentDevice(to: "").currentDeviceName.isEmpty)
    #expect(ManagedMembership.validDeviceName(String(repeating: "λ", count: 48)))
    for name in [" Desk", "Desk ", "bad\nname", "a\u{202E}bc", "bad\0name", String(repeating: "λ", count: 49)] {
        #expect(throws: ManagedError.invalid) {
            try membership.renamingCurrentDevice(to: name)
        }
    }
    let provider = StandaloneProvider()
    #expect(!provider.supportsDeviceRenaming)
    await #expect(throws: ManagedError.unsupported) {
        try await provider.perform(.renameCurrentDevice(membership, name: newName))
    }
}

@Test func managedIdentityChangesRequireVerifiedAdministratorAndKnownTarget() async throws {
    let me = ManagedDevice(id: "me", rights: 7)
    let other = ManagedDevice(id: "other", rights: 4)
    let proof = try ManagedCheckpoint(identity: "identity", head: "head")
    let verified = try ManagedMembership(
        current: me, devices: [me, other], revision: 2, generation: 1, checkpoint: proof)
    #expect(verified.permits(.close))
    #expect(verified.permits(.remove(other)))
    #expect(!verified.permits(.remove(me)))
    #expect(!verified.permits(.remove(ManagedDevice(id: other.id, rights: 7))))
    #expect(!verified.permits(.permissions(me, rights: 6)))
    #expect(!verified.permits(.permissions(other, rights: 4)))
    #expect(!verified.permits(.permissions(other, rights: 8)))
    #expect(verified.permits(.permissions(me, rights: 1)))
    #expect(verified.permits(.permissions(other, rights: 7)))
    let nonAdmin = try ManagedMembership(
        current: other, devices: [me, other], revision: 2, generation: 1, checkpoint: proof)
    #expect(!nonAdmin.permits(.close))
    #expect(!nonAdmin.permits(.permissions(other, rights: 7)))
    let missing = try ManagedMembership(current: me, devices: [me], revision: 1, generation: 1)
    #expect(!missing.permits(.close))
    let hosted = try ManagedMembership(
        current: me, devices: [me], revision: 1, generation: 1,
        hostedPage: URL(string: "https://billing.stripe.com/"), checkpoint: proof)
    #expect(!hosted.permits(.close))
    let standalone = StandaloneProvider()
    #expect(!standalone.supportsRecoveryReview)
    await #expect(throws: ManagedError.unsupported) { try await standalone.perform(.manage(verified, .close)) }
}

@Test func managedIdentityReviewKeepsItsFileAndCannotEnableSetup() async throws {
    let file = URL(fileURLWithPath: "/synthetic.kit")
    let review = try ManagedRecoveryReview(file: file, head: "h", generation: 2, revision: 3, deviceCount: 1)
    #expect(review.file == file)
    #expect(!ManagedSnapshot.recoveryReview(review).canSetUp)
    #expect(!ManagedSnapshot.checkedKit(generation: 2, revision: 3).canRecover)
    #expect(throws: ManagedError.invalid) {
        try ManagedRecoveryReview(file: file, head: "h", generation: 2, revision: 1, deviceCount: 1)
    }
    #expect(throws: ManagedError.invalid) {
        try ManagedRecoveryReview(file: file, head: "", generation: 1, revision: 1, deviceCount: 0)
    }
    await #expect(throws: ManagedError.unsupported) {
        try await StandaloneProvider().perform(.confirmRecovery(review))
    }
}
