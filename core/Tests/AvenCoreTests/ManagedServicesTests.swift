import Testing
import Foundation
@testable import AvenCore

@Test func standaloneManagedServicesNeverActivate() async throws {
    let provider = StandaloneProvider()
    #expect(provider.availability == .excluded)
    let url = URL(fileURLWithPath: "/must-not-be-created")
    for operation: ManagedOperation in [
        .refresh, .checkout, .portal, .activateAndSave(url), .replaceKit(url), .recoverAndRevokeOthers(url),
    ] {
        await #expect(throws: ManagedError.unsupported) {
            try await provider.perform(operation)
        }
    }
}
