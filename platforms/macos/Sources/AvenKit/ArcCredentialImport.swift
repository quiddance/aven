import AvenCore
import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import Security

enum ArcImportError: LocalizedError {
    case keychain, encryption, invalidData

    var errorDescription: String? {
        switch self {
        case .keychain:
            "macOS didn’t allow access to the source browser’s saved sign-ins. You can import Spaces and history without them."
        case .encryption: "Some saved sign-ins use an encryption format Aven couldn’t unlock."
        case .invalidData: "This browser data couldn’t be read safely. Quit the source browser and try importing again."
        }
    }
}

struct ArcDecryptor: Sendable {
    private let key: Data

    init(password: Data) throws {
        var key = Data(count: 16)
        let status = key.withUnsafeMutableBytes { output in
            password.withUnsafeBytes { secret in
                "saltysalt".withCString { salt in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2), secret.baseAddress?.assumingMemoryBound(to: CChar.self),
                        password.count,
                        UnsafeRawPointer(salt).assumingMemoryBound(to: UInt8.self), 9,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                        output.baseAddress?.assumingMemoryBound(to: UInt8.self), 16)
                }
            }
        }
        guard status == kCCSuccess else { throw ArcImportError.encryption }
        self.key = key
    }

    static func fromKeychain(service: String = "Arc Safe Storage") throws -> Self {
        var result: CFTypeRef?
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true,
        ]
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let password = result as? Data,
            !password.isEmpty
        else {
            throw ArcImportError.keychain
        }
        return try Self(password: password)
    }

    func decrypt(_ encrypted: Data, host: String? = nil, cookieVersion: Int = 0) throws -> String {
        guard encrypted.starts(with: Data("v10".utf8)), encrypted.count > 3,
            (encrypted.count - 3).isMultiple(of: kCCBlockSizeAES128)
        else { throw ArcImportError.encryption }
        let ciphertext = encrypted.dropFirst(3)
        var plain = Data(count: ciphertext.count + kCCBlockSizeAES128)
        var length = 0
        let status = plain.withUnsafeMutableBytes { output in
            key.withUnsafeBytes { key in
                let iv = Data(repeating: 32, count: kCCBlockSizeAES128)
                return iv.withUnsafeBytes { iv in
                    ciphertext.withUnsafeBytes { input in
                        CCCrypt(
                            CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                            key.baseAddress, key.count, iv.baseAddress, input.baseAddress, input.count,
                            output.baseAddress, output.count, &length)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw ArcImportError.encryption }
        plain.count = length
        if cookieVersion >= 24 {
            guard let host, plain.starts(with: Data(SHA256.hash(data: Data(host.utf8)))) else {
                throw ArcImportError.encryption
            }
            plain.removeFirst(32)
        }
        guard let value = String(data: plain, encoding: .utf8) else { throw ArcImportError.encryption }
        return value
    }
}

package struct ArcPasswordImport: Sendable {
    let batches: [Data]
    let count: Int
    let skipped: Int

    init(files: [URL], decryptor: ArcDecryptor) throws {
        var batches = [Data](), batch = Data("url,username,password\r\n".utf8)
        var count = 0, skipped = 0, seen = Set<[String]>()
        for file in files {
            let database = try ImportDatabase(file, live: true)
            try database.read(
                """
                SELECT origin_url, username_value, CAST(password_value AS BLOB), blacklisted_by_user, scheme, federation_url
                FROM logins LIMIT 10001
                """
            ) { row in
                guard count + skipped < 10_000 else { throw WorkspaceMigrationError.oversizedFile }
                guard let address = row.text(0), let url = ArcSidebarImport.webURL(address),
                    row.hasIntegers([3, 4]), row.integer(3) == 0, row.integer(4) == 0,
                    row.text(5)?.isEmpty != false, let encrypted = row.blob(2)
                else { skipped += 1; return }
                guard let password = try? decryptor.decrypt(encrypted), !password.isEmpty else { skipped += 1; return }
                let username = row.text(1) ?? ""
                guard seen.insert([url.absoluteString, username]).inserted else { skipped += 1; return }
                let csv = [url.absoluteString, username, password].map(Self.quoted).joined(separator: ",") + "\r\n"
                let bytes = Data(csv.utf8)
                guard bytes.count <= 512 * 1024 else { skipped += 1; return }
                if batch.count + bytes.count > 512 * 1024 {
                    batches.append(batch)
                    batch = Data("url,username,password\r\n".utf8)
                }
                batch.append(bytes)
                count += 1
            }
        }
        if count > 0 { batches.append(batch) }
        self.batches = batches; self.count = count; self.skipped = skipped
    }

    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    @MainActor
    package static func withAnonymousCSV<Result>(_ data: Data, use: (URL) async throws -> Result) async throws -> Result
    {
        var template = Array(
            FileManager.default.temporaryDirectory.appendingPathComponent("aven-arc-import.XXXXXX").path.utf8CString)
        let descriptor = mkstemp(&template)
        guard descriptor >= 0 else { throw ArcImportError.invalidData }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? file.close() }
        // Chromium reads the file on its browser thread pool. Unlink before writing secrets; keep only this descriptor alive.
        guard unlink(template) == 0, fchmod(descriptor, S_IRUSR | S_IWUSR) == 0,
            fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0
        else { throw ArcImportError.invalidData }
        try file.write(contentsOf: data)
        try file.seek(toOffset: 0)
        return try await use(URL(fileURLWithPath: "/dev/fd/\(descriptor)"))
    }
}

extension BrowserCookieImport {
    init(arc file: URL, decryptor: ArcDecryptor, now: Date = Date()) throws {
        let database = try ImportDatabase(file, live: true)
        var version = 0
        try database.read("SELECT value FROM meta WHERE key = 'version'") { row in
            version = Int(row.text(0) ?? "") ?? Int(row.integer(0))
        }
        guard version > 0 else { throw ArcImportError.invalidData }
        var cookies = [Cookie?]()
        try database.read(
            """
            SELECT host_key, top_frame_site_key, name, value, CAST(encrypted_value AS BLOB), path,
                   expires_utc, is_secure, is_httponly, has_expires, is_persistent, samesite, source_scheme
            FROM cookies LIMIT 10001
            """
        ) { row in
            guard cookies.count < Self.maximumRows else { throw WorkspaceMigrationError.oversizedFile }
            guard let host = row.text(0), row.text(1)?.isEmpty == true, let name = row.text(2), let path = row.text(5),
                row.hasIntegers([6, 7, 8, 9, 10, 11, 12]), (0...1).contains(row.integer(7)),
                (0...1).contains(row.integer(8)),
                row.integer(9) == 1, row.integer(10) == 1
            else { cookies.append(nil); return }
            let value: String?
            if let encrypted = row.blob(4), !encrypted.isEmpty {
                value = try? decryptor.decrypt(encrypted, host: host, cookieVersion: version)
            } else {
                value = row.text(3)
            }
            guard let value else { cookies.append(nil); return }
            cookies.append(
                Cookie(
                    domain: host, name: name, value: value, path: path, hostOnly: !host.hasPrefix("."),
                    secure: row.integer(7) == 1, httpOnly: row.integer(8) == 1, sameSite: Int(row.integer(11)),
                    expires: Double(row.integer(6)) / 1_000_000 - 11_644_473_600,
                    sourceHTTPS: row.integer(12) == 2, now: now))
        }
        self.init(cookies)
    }
}
