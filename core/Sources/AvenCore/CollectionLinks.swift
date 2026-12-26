import Foundation

/// The device keeps this receipt even when the source Space has been removed.
package struct CollectionReceipt: Codable, Identifiable {
    package enum State: String, Codable { case publishing, live, withdrawing }
    package let id: String
    package let title: String
    package let count: Int
    package let created: Date
    let digest: Data
    package fileprivate(set) var state: State = .publishing
}

@MainActor
package protocol CollectionTransport {
    func receipts() throws -> [CollectionReceipt]
    func saveReceipts(_ records: [CollectionReceipt]) throws
    func fingerprint(_ data: Data) -> Data
    func newID() -> String
    func sendSnapshot(_ data: Data, id: String) async throws
    func ownedSnapshot(_ id: String) async throws -> CollectionDocument
    func withdrawSnapshot(_ id: String) async throws
}

extension CollectionTransport {
    private func record(_ receipt: CollectionReceipt, remove: Bool = false) throws {
        var records = try receipts().filter { $0.id != receipt.id }
        if !remove { records.insert(receipt, at: 0) }
        try saveReceipts(records)
    }

    /// Serialize mutations with the same workspace lock as other publications.
    package func publishSnapshot(_ document: CollectionDocument, current: () -> Bool) async throws -> String {
        guard document.isValid, current() else { throw CocoaError(.fileReadCorruptFile) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(document)
        guard data.count <= CollectionDocument.maxBytes else { throw CocoaError(.fileReadTooLarge) }
        let digest = fingerprint(data)
        var receipt: CollectionReceipt
        var send = true
        if let previous = try receipts().first(where: { $0.digest == digest }) {
            guard previous.state != .withdrawing else { throw CocoaError(.userCancelled) }
            receipt = previous
            // A lost publish acknowledgement must not produce a second working URL.
            if previous.state == .live { return previous.id }
            if let remote = try? await ownedSnapshot(previous.id) {
                guard remote == document else { throw CocoaError(.fileReadCorruptFile) }
                send = false
            }
        } else {
            receipt = CollectionReceipt(
                id: newID(), title: document.title, count: document.items.count,
                created: Date(), digest: digest)
            try record(receipt)
        }
        if send {
            guard current() else { throw CocoaError(.userCancelled) }
            try await sendSnapshot(data, id: receipt.id)
        }
        receipt.state = .live
        try record(receipt)
        return receipt.id
    }

    package func revokeSnapshot(_ id: String) async throws {
        guard var receipt = try receipts().first(where: { $0.id == id }) else { return }
        receipt.state = .withdrawing
        try record(receipt)
        try await withdrawSnapshot(id)
        try record(receipt, remove: true)
    }
}

extension CollectionDocument {
    package static func viewerURL(_ id: String, origin: URL) -> URL {
        origin.appendingPathComponent("collection").appendingPathComponent(id)
    }

    package static func collectionID(_ url: URL, origin: URL?) -> String? {
        let id = url.lastPathComponent
        guard let origin, id.utf8.count == 43, (try? Data(snapshotToken: id))?.count == 32,
            url.absoluteString == viewerURL(id, origin: origin).absoluteString
        else { return nil }
        return id
    }
}
