import Foundation

/// Untrusted file data. An import never supplies a link, native identifier or deletion instruction.
package struct ProfileVaultTransfer: Sendable {
    enum Item: Sendable {
        case login(URL, String, String)
        case payment(ProfilePayment)
    }
    package static let byteLimit = ProfileLoginImport.byteLimit
    private(set) var items: [Item] = []
    private(set) var count = 0
    package init() {}

    package mutating func skip() throws {
        guard count < 10_000 else { throw WorkspaceMigrationError.oversizedFile }
        count += 1
    }

    package mutating func login(_ url: URL, username: String, password: String) throws {
        try skip()
        guard url.absoluteString.utf8.count <= 8192 else { return }
        items.append(.login(url, username, password))
    }

    package mutating func payment(number: String, name: String, expiry: String) throws {
        try skip()
        let parts = expiry.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].utf8.count == 2,
            let card = ProfilePayment([
                "cc-number": number, "cc-name": name,
                "cc-exp-month": String(parts[1]), "cc-exp-year": String(parts[0]),
            ])
        else { return }
        items.append(.payment(card))
    }

    package mutating func passwordsCSV(_ data: Data) throws {
        try ProfileLoginImport.read(data) { address, username, password in
            guard let url = URL(string: address) else { try skip(); return }
            try login(url, username: username, password: password)
        }
    }
}

/// A deletion receipt contains no password, username, full card number or field values.
package struct VaultRemoval: Identifiable, Codable, Equatable, Sendable {
    package let id: UUID
    package let profile: UUID
    package let site: String?
    package let link: VaultLink
    package var pending: Bool
}
