import AuthenticationServices
import AvenCore
import CryptoKit
import XCTest
@testable import AvenKit

@MainActor
final class ProfileTransferTests: XCTestCase {
    func testUserSelectedCredentialDataImportsOnceWithoutSecurityCodes() async throws {
        guard #available(macOS 26, *) else { throw XCTSkip("Requires credential exchange types") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("fixture.json")
        let target = try XCTUnwrap(URL(string: "https://watch.example.test"))
        func field(_ value: String) -> ASImportableEditableField {
            ASImportableEditableField(id: nil, fieldType: .string, value: value)
        }
        let pair: [ASImportableCredential] = [
            .basicAuthentication(.init(userName: field("demo"), password: field("example"))),
            .creditCard(
                .init(
                    number: field("4242424242424242"), fullName: field("Fixture"), cardType: nil,
                    verificationNumber: field("123"), pin: field("1234"), expiryDate: field("2099-10"), validFrom: nil)),
        ]
        let item = ASImportableItem(
            id: Data([1]), created: Date(), lastModified: Date(), title: "demo",
            scope: ASImportableCredentialScope(urls: [target]), credentials: pair)
        let account = ASImportableAccount(
            id: Data([2]), userName: "fixture", email: "fixture@example.test", collections: [], items: [item])
        let data = ASExportedCredentialData(
            accounts: [account], formatVersion: .v1, exporterRelyingPartyIdentifier: "example.test",
            exporterDisplayName: "Fixture", timestamp: Date())
        try JSONEncoder().encode(data).write(to: file)
        let batch = try VaultTransferFile.read(file)
        let profile = UUID()
        let key = SymmetricKey(size: .bits256)
        let vault = ProfileVault(storage: LocalVaultStorage(directory: root, key: { _, _ in key }))
        let policy = ProfileFillPolicy([
            "offerToSavePasswords": true, "passwordSuggestions": true, "fillPaymentMethods": true,
        ])
        let result = try await vault.importTransfer(batch, profile: profile, policy: policy)
        XCTAssertEqual(result.imported, 2)
        let entries = try await vault.entries(profile)
        let card = try XCTUnwrap(entries.first(where: \.payment))
        try await vault.fill(card, profile: profile, url: target, policy: policy) { fields in
            XCTAssertEqual(Set(fields.keys), ["cc-number", "cc-name", "cc-exp-month", "cc-exp-year", "cc-exp"])
        }
        try Data("{}".utf8).write(to: file)
        XCTAssertThrowsError(try VaultTransferFile.read(file))
        let untouched = try await vault.entries(profile)
        XCTAssertEqual(untouched, entries)
    }
}
