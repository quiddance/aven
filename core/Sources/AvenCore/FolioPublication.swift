import Foundation

/// The encoded field names are part of the existing encrypted journal.
package struct FolioPublication: Codable {
    package enum Visibility: String, Codable { case invite, publicRead, publicEdit }
    package let id: String
    package let key: Data
    package let visibility: Visibility
    package var revision: Int
    package var synced: Data?
    package var pendingWrite: Data?
    package var withdrawalPending: Bool?
    package var pendingInstall: FolioReconciliation.Install?
    package var actor: UUID?
    package var visitorNames: [String: String]?

    package init(id: String, key: Data, visibility: Visibility, revision: Int) {
        self.id = id
        self.key = key
        self.visibility = visibility
        self.revision = revision
    }

    package func canSync(saved: Bool = true) -> Bool {
        FolioReconciliation.canSync(revision: revision, withdrawing: withdrawalPending == true, saved: saved)
    }
}

package struct FolioDownload {
    package let body: String
    package let id: String
    package let digest: Data
    package let document: FolioShareDocument
    package let manifest: FolioMediaManifest?
    package let revision: Int

    package init(
        body: String, id: String, digest: Data, document: FolioShareDocument, manifest: FolioMediaManifest?,
        revision: Int
    ) {
        self.body = body
        self.id = id
        self.digest = digest
        self.document = document
        self.manifest = manifest
        self.revision = revision
    }
}

/// A host retains its own additional journal fields across each atomic save.
package protocol FolioPublicationJournal {
    var documents: [UUID: FolioPublication] { get set }
}

@MainActor
package protocol FolioPublicationReplica {
    var hasBase: Bool { get }
    func stage(_ body: String, at revision: Int) throws
    func load(_ revision: Int, digest: Data?) throws -> FolioShareDocument
    func retire(before revision: Int)
}

/// Preparation is side-effect free. The host may persist chunks only once
/// the publication key is durable and any previous attempt has been checked.
package struct FolioUpload {
    package let body: String
    package let assets: [String]
    package let sendAssets: @MainActor () async throws -> Void
    package init(body: String, assets: [String], sendAssets: @escaping @MainActor () async throws -> Void) {
        self.body = body
        self.assets = assets
        self.sendAssets = sendAssets
    }
}

/// The caller holds the workspace lease throughout each operation. Keep
/// credentials, sealed files, transport and presentation behind the host.
@MainActor
package protocol FolioPublicationHost {
    associatedtype Journal: FolioPublicationJournal
    associatedtype Replica: FolioPublicationReplica
    func loadJournal() throws -> Journal
    func saveJournal(_ value: Journal) throws
    func newPublication(_ visibility: FolioPublication.Visibility) -> FolioPublication
    func replica(for record: FolioPublication) -> Replica
    func retireAssets(_ record: FolioPublication, keeping: [String])

    func saved(_ local: UUID) -> Bool
    func modified(_ local: UUID) -> Date?
    func generation(_ local: UUID) -> UUID
    func snapshot(_ local: UUID, legacy: Bool) throws -> FolioShareDocument
    func priorImageFingerprint(_ local: UUID) throws -> Data
    func sanitized(_ document: FolioShareDocument) throws -> FolioShareDocument
    func fingerprint(_ document: FolioShareDocument) throws -> Data
    func rebase(_ current: FolioShareDocument, from: FolioShareDocument, onto: FolioShareDocument) throws
        -> FolioShareDocument
    func duplicate(_ local: UUID) throws -> UUID
    func installMedia(_ next: FolioShareDocument, for local: UUID) throws
    func replace(_ local: UUID, with document: FolioShareDocument) throws

    func download(_ local: UUID) async throws -> FolioDownload
    func prepare(_ document: FolioShareDocument, record: FolioPublication, actor: UUID, previous: FolioDownload?) throws
        -> FolioUpload
    func sendFirst(_ upload: FolioUpload, record: FolioPublication) async throws
    func digest(_ body: String) -> Data
    func write(_ upload: FolioUpload, record: FolioPublication) async throws -> Int
    func receipt(_ id: String, revision: Int) async throws -> Data
    func unshare(_ id: String) async throws

    func canApply(_ local: UUID) -> Bool
    func confirmed(_ record: FolioPublication, document: FolioShareDocument)
    func stop(_ id: String)
    func schedule(_ local: UUID)
}
