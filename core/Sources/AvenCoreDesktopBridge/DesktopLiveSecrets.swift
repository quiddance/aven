import AvenCore
import Foundation
#if os(Windows)
    import WinSDK
#endif

// Never put tokens in a workspace, a URL, a bridge response or a log. Bind
// the credential to both the connection and the server before releasing it.
struct DesktopLiveSecrets {
    private struct Record: Codable {
        let service: LiveFolderService
        let site: URL?
        let credential: LiveFolderCredential
    }

    private let key: String
    private let source: LiveFolderSource

    init(_ source: LiveFolderSource) throws {
        guard let profile = source.profileID else { throw LiveFolderAPIError.invalid }
        key = "Aven.LiveFolders.\(profile.uuidString).\(source.connectionID.uuidString)"
        self.source = source
    }

    func load() throws -> LiveFolderCredential? {
        #if os(Windows)
            var item: UnsafeMutablePointer<CREDENTIALW>?
            guard key.withCString(encodedAs: UTF16.self, { CredReadW($0, 1, 0, &item) }) else {
                if GetLastError() == ERROR_NOT_FOUND { return nil }
                throw LiveFolderAPIError.credentials
            }
            guard let item else { throw LiveFolderAPIError.credentials }
            defer { CredFree(item) }
            guard let bytes = item.pointee.CredentialBlob else { throw LiveFolderAPIError.credentials }
            let record = try JSONDecoder().decode(
                Record.self, from: Data(bytes: bytes, count: Int(item.pointee.CredentialBlobSize)))
            guard source.site == record.site, source.service == record.service else { return nil }
            return record.credential
        #else
            throw LiveFolderAPIError.credentials
        #endif
    }

    func store(_ value: LiveFolderCredential?) throws {
        #if os(Windows)
            guard let value else {
                if !key.withCString(encodedAs: UTF16.self, { CredDeleteW($0, 1, 0) }),
                    GetLastError() != ERROR_NOT_FOUND
                {
                    throw LiveFolderAPIError.credentials
                }
                return
            }
            var bytes = try JSONEncoder().encode(Record(service: source.service, site: source.site, credential: value))
            guard bytes.count <= 2560 else { throw LiveFolderAPIError.credentials }
            defer { bytes.resetBytes(in: 0..<bytes.count) }
            var record = CREDENTIALW()
            record.Type = 1  // CRED_TYPE_GENERIC
            record.Persist = 2  // CRED_PERSIST_LOCAL_MACHINE
            record.CredentialBlobSize = DWORD(bytes.count)
            let success = key.withCString(encodedAs: UTF16.self) { target in
                bytes.withUnsafeMutableBytes { raw -> Bool in
                    record.TargetName = UnsafeMutablePointer(mutating: target)
                    record.CredentialBlob = raw.bindMemory(to: UInt8.self).baseAddress
                    return CredWriteW(&record, 0)
                }
            }
            guard success else { throw LiveFolderAPIError.credentials }
        #else
            throw LiveFolderAPIError.credentials
        #endif
    }
}
