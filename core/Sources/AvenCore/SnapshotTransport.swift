import Foundation

package enum SnapshotError: Error {
    case invalid, tooLarge, missingMedia, unavailable, busy, conflict
}

package protocol SnapshotStorage {
    var file: URL { get }
}

/// A workspace has one publisher even when two adapters or windows use
/// separate transport instances. The existing journal URL identifies it.
@MainActor
private enum SnapshotLeases {
    static var active = Set<URL>()
}

@MainActor
package struct SnapshotTransport<Storage: SnapshotStorage> {
    package let base: URL
    package let vault: Storage
    package let accessible: () -> Bool
    private let exchange: (String, Data) async throws -> Data

    package init(
        base: URL, vault: Storage, accessible: @escaping () -> Bool,
        exchange: @escaping (String, Data) async throws -> Data
    ) {
        self.base = base
        self.vault = vault
        self.accessible = accessible
        self.exchange = exchange
    }

    package var busy: Bool { SnapshotLeases.active.contains(vault.file) }

    package func lock() throws {
        guard accessible() else { throw SnapshotError.unavailable }
        guard SnapshotLeases.active.insert(vault.file).inserted else { throw SnapshotError.busy }
    }

    package func unlock() { SnapshotLeases.active.remove(vault.file) }

    package func request(_ op: String, _ id: String, _ fields: [String: Any] = [:]) async throws -> Data {
        guard accessible() else { throw SnapshotError.unavailable }
        let data = try JSONSerialization.data(
            withJSONObject: fields.merging(["op": op, "id": id]) { _, new in new })
        let response = try await exchange(op, data)
        guard accessible() else { throw SnapshotError.unavailable }
        return response
    }
}

extension Data {
    package var snapshotToken: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    package init(snapshotToken value: String) throws {
        let b64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: b64 + String(repeating: "=", count: (4 - b64.utf8.count % 4) % 4)),
            data.snapshotToken == value
        else { throw SnapshotError.invalid }
        self = data
    }
}
