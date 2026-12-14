import AvenCore
import Foundation

// This reader recognizes bookmark export records only. It never renders HTML,
// resolves external resources or loads the URLs it encounters.
enum DesktopBookmarkFile: Int32 {
    case html, markdown, chromium

    func read(_ bytes: Data) throws -> BookmarkImport {
        guard bytes.count <= BookmarkImport.maximumFileSize else { throw WorkspaceMigrationError.oversizedFile }
        switch self {
        case .chromium:
            return try .chromium(bytes)
        case .html:
            return try BookmarkImport(html: bytes, root: BookmarkNode.parse)
        case .markdown:
            let pattern = try NSRegularExpression(
                pattern: #"(?<!!)\[([^\]\[]*)\]\(([^\s()]+(?:\([^\s()]*\)[^\s()]*)*)\)|<(https?://[^\s<>]+)>"#)
            return try BookmarkImport(markdown: bytes) { line in
                let text = line as NSString
                let range = NSRange(location: 0, length: text.length)
                return pattern.matches(in: line, range: range).compactMap { match in
                    let named = match.range(at: 1).location != NSNotFound
                    let address = text.substring(with: match.range(at: named ? 2 : 3))
                    guard let url = URL(string: address) else { return nil }
                    return (url, named ? text.substring(with: match.range(at: 1)) : "")
                }
            }
        }
    }
}

private final class BookmarkNode: BookmarkHTMLNode {
    let bookmarkName: String?
    var bookmarkText = ""
    var bookmarkHref = ""
    var bookmarkChildren: [BookmarkNode] = []

    init(_ name: String) {
        bookmarkName = name
    }

    // A Netscape export uses DL nesting, optional DT end tags and quoted
    // attributes. Only materialize lists, folder headings and bookmark links.
    static func parse(_ source: String) throws -> BookmarkNode {
        let root = BookmarkNode("root")
        var lists = [root]
        var current: BookmarkNode?
        var remaining = source[...]
        var records = 0
        while let start = remaining.firstIndex(of: "<") {
            if let current { current.bookmarkText += remaining[..<start] }
            remaining = remaining[remaining.index(after: start)...]
            if remaining.hasPrefix("!--") {
                guard let end = remaining.range(of: "-->") else { throw WorkspaceMigrationError.invalidBookmarks }
                remaining = remaining[end.upperBound...]
                continue
            }
            let tag = try readTag(&remaining)
            let name = tag.prefix { !$0.isWhitespace }.lowercased()
            switch name {
            case "dl", "h3", "a":
                guard current == nil, lists.count < 96, records < 60_000 else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                records += 1
                let node = BookmarkNode(name)
                lists[lists.count - 1].bookmarkChildren.append(node)
                if name == "dl" {
                    lists.append(node)
                } else {
                    current = node
                    if name == "a" { node.bookmarkHref = decode(try href(tag.dropFirst())) }
                }
            case "/dl":
                guard lists.count > 1, current == nil else { throw WorkspaceMigrationError.invalidBookmarks }
                lists.removeLast()
            case "/a", "/h3":
                guard let node = current, node.bookmarkName == String(name.dropFirst()) else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                node.bookmarkText = decode(node.bookmarkText[...])
                current = nil
            case "script", "style", "template", "iframe", "object":
                throw WorkspaceMigrationError.invalidBookmarks
            default: break
            }
        }
        guard lists.count == 1, current == nil else { throw WorkspaceMigrationError.invalidBookmarks }
        return root
    }

    private static func readTag(_ input: inout Substring) throws -> Substring {
        var quote: Character?
        for index in input.indices {
            let char = input[index]
            if char == quote {
                quote = nil
            } else if quote == nil {
                if char == ">" {
                    let tag = input[..<index]
                    input = input[input.index(after: index)...]
                    return tag
                }
                if char == "\"" || char == "'" { quote = char }
                if char == "<" { break }
            }
        }
        throw WorkspaceMigrationError.invalidBookmarks
    }

    private static func href(_ attributes: Substring) throws -> Substring {
        var rest = attributes
        while !rest.isEmpty {
            rest = rest.drop(while: \.isWhitespace)
            let key = rest.prefix { !$0.isWhitespace && $0 != "=" }
            guard !key.isEmpty else { break }
            rest = rest[key.endIndex...].drop(while: \.isWhitespace)
            guard rest.first == "=" else { continue }
            rest = rest.dropFirst().drop(while: \.isWhitespace)
            guard let quote = rest.first else { break }
            let value: Substring
            if quote == "\"" || quote == "'" {
                rest = rest.dropFirst()
                guard let end = rest.firstIndex(of: quote) else { throw WorkspaceMigrationError.invalidBookmarks }
                value = rest[..<end]
                rest = rest[rest.index(after: end)...]
            } else {
                value = rest.prefix { !$0.isWhitespace }
                rest = rest[value.endIndex...]
            }
            if key.lowercased() == "href" { return value }
        }
        return ""
    }

    private static func decode(_ input: Substring) -> String {
        var result = ""
        var rest = input
        while let amp = rest.firstIndex(of: "&") {
            result += rest[..<amp]
            rest = rest[rest.index(after: amp)...]
            guard let end = rest.prefix(12).firstIndex(of: ";") else {
                result += "&"
                continue
            }
            let key = rest[..<end]
            switch key {
            case "amp": result += "&"
            case "lt": result += "<"
            case "gt": result += ">"
            case "quot": result += "\""
            case "apos": result += "'"
            case "nbsp": result += " "
            default:
                let hex = key.hasPrefix("#x") || key.hasPrefix("#X")
                guard key.first == "#", let n = UInt32(key.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                    let scalar = UnicodeScalar(n), scalar.value > 0
                else {
                    result += "&"
                    continue
                }
                result.unicodeScalars.append(scalar)
            }
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }
}
