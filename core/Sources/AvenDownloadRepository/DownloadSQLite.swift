import AvenSystemSQLite
import Foundation

final class DownloadSQLite {
    enum Value { case text(String), number(Double), integer(Int64), data(Data), null }

    private let handle: OpaquePointer

    init(_ url: URL) throws {
        guard url.isFileURL else { throw DownloadRepository.Failure.invalidRecord }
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

    deinit { sqlite3_close(handle) }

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
        try expect(sqlite3_exec(handle, sql, nil, nil, nil), SQLITE_OK)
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
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }

    static func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        optionalText(statement, column) ?? ""
    }

    private func statement<Result>(
        _ sql: String, _ values: [Value], body: (OpaquePointer) throws -> Result
    ) throws -> Result {
        var pointer: OpaquePointer?
        try expect(sqlite3_prepare_v2(handle, sql, -1, &pointer, nil), SQLITE_OK)
        guard let pointer else { throw DownloadRepository.Failure.invalidRecord }
        defer { sqlite3_finalize(pointer) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .text(let text): result = sqlite3_bind_text(pointer, index, text, -1, copy)
            case .number(let number): result = sqlite3_bind_double(pointer, index, number)
            case .integer(let integer): result = sqlite3_bind_int64(pointer, index, integer)
            case .data(let data):
                guard let count = Int32(exactly: data.count) else { throw DownloadRepository.Failure.invalidRecord }
                result = data.withUnsafeBytes { sqlite3_bind_blob(pointer, index, $0.baseAddress, count, copy) }
            case .null: result = sqlite3_bind_null(pointer, index)
            }
            try expect(result, SQLITE_OK)
        }
        return try body(pointer)
    }

    private func expect(_ result: Int32, _ expected: Int32) throws {
        guard result == expected else { throw DownloadRepository.Failure.sqlite(result) }
    }
}
