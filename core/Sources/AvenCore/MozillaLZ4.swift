import Foundation

/// Mozilla's length-prefixed raw LZ4 JSON container; bounded independently of its declared length.
package enum MozillaLZ4 {
    package static func decode(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count >= 13, bytes.count <= 16 * 1024 * 1024,
            Array(bytes.prefix(8)) == Array("mozLz40\0".utf8)
        else { throw WorkspaceMigrationError.invalidBookmarks }
        let size = (0..<4).reduce(0) { $0 | Int(bytes[8 + $1]) << (8 * $1) }
        guard size > 0, size <= 64 * 1024 * 1024 else { throw WorkspaceMigrationError.oversizedFile }
        var output = [UInt8]()
        output.reserveCapacity(size)
        var cursor = 12
        func length(_ initial: Int) throws -> Int {
            var count = initial
            if initial == 15 {
                while true {
                    guard cursor < bytes.count else { throw WorkspaceMigrationError.invalidBookmarks }
                    let next = Int(bytes[cursor])
                    cursor += 1
                    count += next
                    guard count <= size else { throw WorkspaceMigrationError.invalidBookmarks }
                    if next < 255 { break }
                }
            }
            return count
        }
        while cursor < bytes.count {
            let token = Int(bytes[cursor])
            cursor += 1
            let literals = try length(token >> 4)
            guard literals <= bytes.count - cursor, literals <= size - output.count else {
                throw WorkspaceMigrationError.invalidBookmarks
            }
            output.append(contentsOf: bytes[cursor..<cursor + literals])
            cursor += literals
            if cursor == bytes.count { break }
            guard cursor + 2 <= bytes.count else { throw WorkspaceMigrationError.invalidBookmarks }
            let offset = Int(bytes[cursor]) | Int(bytes[cursor + 1]) << 8
            cursor += 2
            let matches = try length(token & 15) + 4
            guard offset > 0, offset <= output.count, matches <= size - output.count else {
                throw WorkspaceMigrationError.invalidBookmarks
            }
            for _ in 0..<matches { output.append(output[output.count - offset]) }
        }
        guard output.count == size else { throw WorkspaceMigrationError.invalidBookmarks }
        return Data(output)
    }
}
