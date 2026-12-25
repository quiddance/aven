import Foundation

/// Only the explicit Import Passwords action supplies an export. Parse in memory and fail the
/// entire batch on malformed quoting, so a shifted column cannot become a login.
enum ProfileLoginImport {
    static let byteLimit = 16 * 1024 * 1024

    static func read(_ data: Data, consume: (String, String, String) throws -> Void) throws {
        guard data.count <= byteLimit else { throw WorkspaceMigrationError.oversizedFile }
        guard let text = String(data: data, encoding: .utf8) else { throw ProfileDataImportError.invalidFile }
        var header: [String]?
        var row: [String] = []
        var value = ""
        var quoted = false
        var closed = false

        func finishField() throws {
            guard row.count < 64 else { throw ProfileDataImportError.invalidFile }
            row.append(value)
            value = ""
            closed = false
        }

        func finishRow() throws {
            try finishField()
            defer { row.removeAll(keepingCapacity: true) }
            if row == [""] { return }
            if let header {
                guard row.count == header.count, let url = header.firstIndex(of: "url"),
                    let username = header.firstIndex(of: "username"), let password = header.firstIndex(of: "password")
                else { throw ProfileDataImportError.invalidFile }
                try consume(row[url], row[username], row[password])
            } else {
                let names = row.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                guard Set(names).count == names.count, Set(["url", "username", "password"]).isSubset(of: names)
                else { throw ProfileDataImportError.unsupportedFormat }
                header = names
            }
        }

        var chars = text.unicodeScalars.drop(while: { $0 == "\u{FEFF}" }).makeIterator()
        while let c = chars.next() {
            if c == "\"" {
                if quoted {
                    quoted = false
                    closed = true
                } else {
                    guard closed || value.isEmpty else { throw ProfileDataImportError.invalidFile }
                    if closed { value.append("\"") }
                    quoted = true
                    closed = false
                }
            } else if !quoted && c == "," {
                try finishField()
            } else if !quoted && (c == "\r" || c == "\n") {
                try finishRow()
            } else {
                guard !closed else { throw ProfileDataImportError.invalidFile }
                value.unicodeScalars.append(c)
            }
        }
        guard !quoted else { throw ProfileDataImportError.invalidFile }
        try finishRow()
        guard header != nil else { throw ProfileDataImportError.unsupportedFormat }
    }
}
