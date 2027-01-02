import Foundation

/// Shared by the desktop owner and the isolated Mac host. Never log payloads.
struct FindWireIntent: Decodable {
    struct Modifiers: Decodable, Equatable {
        let shift, control, alt, command: Bool
    }

    enum Navigation: Equatable {
        case previous, next, submit(Modifiers)
    }

    let generation: UInt64
    enum CodingKeys: String, CodingKey {
        case generation, edit, error, action, submit
        case queryRevision = "query_revision"
    }
    let queryRevision: UInt64?
    let edit, error, action: String?
    let submit: Modifiers?

    var navigation: Navigation? {
        if let submit { return .submit(submit) }
        switch action {
        case "find.previous": return .previous
        case "find.next": return .next
        default: return nil
        }
    }

    static func decode(_ data: Data) -> Self? {
        // Eidos #23 crates/eidos/src/embedding.rs MAX_PAYLOAD, also enforced on emission.
        guard data.count <= 1 << 20, let fields = fieldCount(data),
            let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return nil }
        if value.action == "find.close" { return fields == 2 ? value : nil }
        guard let revision = value.queryRevision, revision > 0,
            value.edit != nil || value.error == "edit-undelivered" || value.navigation != nil,
            fields == (value.submit == nil ? 3 : 7)
        else { return nil }
        return value
    }

    // JSONDecoder ignores duplicate and unexpected fields and can coerce decimal numbers.
    // Count keys outside strings. Only the submit payload nests, with four required Booleans.
    private static func fieldCount(_ data: Data) -> Int? {
        var fields = 0
        var quoted = false
        var escaped = false
        var previous: UInt8 = 0
        for byte in data {
            if escaped { escaped = false; continue }
            if quoted && byte == UInt8(ascii: "\\") { escaped = true; continue }
            if byte == UInt8(ascii: "\"") { quoted.toggle() }
            if quoted { previous = 0; continue }
            switch byte {
            case 9, 10, 13, 32: continue
            case UInt8(ascii: ":"): fields += 1
            case UInt8(ascii: "}") where previous == UInt8(ascii: ","): return nil
            case UInt8(ascii: "e") where (48...57).contains(previous): return nil
            case 0, UInt8(ascii: "."), UInt8(ascii: "E"), UInt8(ascii: "["), UInt8(ascii: "]"): return nil
            default: break
            }
            previous = byte
        }
        return fields
    }
}
