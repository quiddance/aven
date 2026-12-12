import AvenSystemSQLite
import Foundation
#if os(Windows)
    import WinSDK
#endif

final class DownloadSQLite {
    enum Value: Codable, Equatable {
        case text(String), number(Double), integer(Int64), data(Data), null

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.text(let lhs), .text(let rhs)): lhs.utf8.elementsEqual(rhs.utf8)
            case (.number(let lhs), .number(let rhs)): lhs == rhs
            case (.integer(let lhs), .integer(let rhs)): lhs == rhs
            case (.data(let lhs), .data(let rhs)): lhs == rhs
            case (.null, .null): true
            default: false
            }
        }
    }

    private var handle: OpaquePointer?
    private let url: URL

    init(_ url: URL) throws {
        guard url.isFileURL else { throw DownloadRepository.Failure.invalidRecord }
        self.url = url
        var handle: OpaquePointer?
        let result = (try Self.databasePath(url)).withCString { path in
            sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        }
        guard result == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw DownloadRepository.Failure.sqlite(result)
        }
        self.handle = handle
        sqlite3_busy_timeout(handle, 2000)
    }

    deinit { if let handle { sqlite3_close(handle) } }

    func drainAndClose() throws {
        let handle = try connection()
        try execute("PRAGMA synchronous=FULL")
        try expect(sqlite3_db_cacheflush(handle), SQLITE_OK)
        try checkpoint()
        try expect(sqlite3_close(handle), SQLITE_OK)
        self.handle = nil
    }

    func closeUnavailable() throws {
        try expect(sqlite3_close(try connection()), SQLITE_OK)
        handle = nil
    }

    func checkpoint() throws {
        try expect(sqlite3_wal_checkpoint_v2(try connection(), nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil), SQLITE_OK)
    }

    func isDistinctFile(from other: DownloadSQLite) throws -> Bool {
        _ = try connection()
        _ = try other.connection()
        return try fileIdentity() != other.fileIdentity()
    }

    private func fileIdentity() throws -> [UInt64] {
        #if os(Windows)
            let name = Array(try Self.databasePath(url).utf16) + [0]
            let opened = name.withUnsafeBufferPointer {
                CreateFileW(
                    $0.baseAddress, DWORD(FILE_READ_ATTRIBUTES),
                    DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING),
                    DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)
            }
            guard let opened, opened != INVALID_HANDLE_VALUE else { throw DownloadRepository.Failure.invalidRecord }
            defer { CloseHandle(opened) }
            var info = BY_HANDLE_FILE_INFORMATION()
            guard GetFileInformationByHandle(opened, &info),
                info.dwFileAttributes & DWORD(FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_DIRECTORY) == 0
            else { throw DownloadRepository.Failure.invalidRecord }
            return [UInt64(info.dwVolumeSerialNumber), UInt64(info.nFileIndexHigh) << 32 | UInt64(info.nFileIndexLow)]
        #else
            let info = try FileManager.default.attributesOfItem(atPath: Self.databasePath(url))
            guard info[.type] as? FileAttributeType == .typeRegular,
                let volume = info[.systemNumber] as? NSNumber, let file = info[.systemFileNumber] as? NSNumber
            else { throw DownloadRepository.Failure.invalidRecord }
            return [volume.uint64Value, file.uint64Value]
        #endif
    }

    static func databasePath(_ url: URL) throws -> String {
        #if os(Windows)
            var path = url.path(percentEncoded: false)
            if path.hasPrefix("/"), path.dropFirst(2).first == ":" { path.removeFirst() }
            guard path.dropFirst().first == ":", path.dropFirst(2).first == "/" else {
                throw DownloadRepository.Failure.invalidRecord
            }
        #else
            let path = url.path(percentEncoded: false)
            guard path.hasPrefix("/") else { throw DownloadRepository.Failure.invalidRecord }
        #endif
        return path
    }

    func execute(_ sql: String) throws {
        try expect(sqlite3_exec(try connection(), sql, nil, nil, nil), SQLITE_OK)
    }

    func transaction(_ operation: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try operation()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func write(_ sql: String, _ values: [Value]) throws {
        try statement(sql, values) { try expect(sqlite3_step($0), SQLITE_DONE) }
    }

    func first<Row>(_ sql: String, _ values: [Value], map: (OpaquePointer) throws -> Row) throws -> Row? {
        try statement(sql, values) { statement in
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW { return try map(statement) }
            try expect(result, SQLITE_DONE)
            return nil
        }
    }

    func rows<Row>(_ sql: String, _ values: [Value], map: (OpaquePointer) throws -> Row) throws -> [Row] {
        try statement(sql, values) { statement in
            var result = [Row]()
            var state = sqlite3_step(statement)
            while state == SQLITE_ROW {
                result.append(try map(statement))
                state = sqlite3_step(statement)
            }
            try expect(state, SQLITE_DONE)
            return result
        }
    }

    static func optionalText(_ statement: OpaquePointer, _ column: Int32) -> String? {
        guard let pointer = sqlite3_column_text(statement, column) else { return nil }
        return String(
            bytes: UnsafeBufferPointer(start: pointer, count: Int(sqlite3_column_bytes(statement, column))),
            encoding: .utf8)
    }

    static func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        optionalText(statement, column) ?? ""
    }

    static func values(_ statement: OpaquePointer) throws -> [Value] {
        try (0..<sqlite3_column_count(statement)).map { column in
            switch sqlite3_column_type(statement, column) {
            case SQLITE_NULL: return .null
            case SQLITE_INTEGER: return .integer(sqlite3_column_int64(statement, column))
            case SQLITE_FLOAT: return .number(sqlite3_column_double(statement, column))
            case SQLITE_TEXT:
                guard let text = optionalText(statement, column) else { throw DownloadRepository.Failure.invalidRecord }
                return .text(text)
            case SQLITE_BLOB:
                let count = Int(sqlite3_column_bytes(statement, column))
                guard count > 0 else { return .data(Data()) }
                guard let pointer = sqlite3_column_blob(statement, column) else {
                    throw DownloadRepository.Failure.invalidRecord
                }
                return .data(Data(bytes: pointer, count: count))
            default: throw DownloadRepository.Failure.invalidRecord
            }
        }
    }

    private func statement<Result>(
        _ sql: String, _ values: [Value], body: (OpaquePointer) throws -> Result
    ) throws -> Result {
        var pointer: OpaquePointer?
        try expect(sqlite3_prepare_v2(try connection(), sql, -1, &pointer, nil), SQLITE_OK)
        guard let pointer else { throw DownloadRepository.Failure.invalidRecord }
        defer { sqlite3_finalize(pointer) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .text(let text):
                guard let count = Int32(exactly: text.utf8.count) else {
                    throw DownloadRepository.Failure.invalidRecord
                }
                result = text.withCString { sqlite3_bind_text(pointer, index, $0, count, copy) }
            case .number(let number): result = sqlite3_bind_double(pointer, index, number)
            case .integer(let integer): result = sqlite3_bind_int64(pointer, index, integer)
            case .data(let data):
                guard let count = Int32(exactly: data.count) else { throw DownloadRepository.Failure.invalidRecord }
                result =
                    count == 0
                    ? sqlite3_bind_zeroblob(pointer, index, 0)
                    : data.withUnsafeBytes { sqlite3_bind_blob(pointer, index, $0.baseAddress, count, copy) }
            case .null: result = sqlite3_bind_null(pointer, index)
            }
            try expect(result, SQLITE_OK)
        }
        return try body(pointer)
    }

    private func expect(_ result: Int32, _ expected: Int32) throws {
        guard result == expected else { throw DownloadRepository.Failure.sqlite(result) }
    }

    private func connection() throws -> OpaquePointer {
        guard let handle else { throw DownloadRepository.Failure.invalidRecord }
        return handle
    }
}
