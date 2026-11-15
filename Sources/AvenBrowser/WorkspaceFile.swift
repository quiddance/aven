import AvenCore
import Foundation
import libxml2
#if os(iOS)
    import AvenWebKit
#endif

package enum WorkspaceFile {
    package static func read(_ url: URL, maximumSize: Int) throws -> Data {
        try coordinateRead(url) { try readLocal($0, maximumSize: maximumSize) }
    }

    private static func coordinateRead<Value>(_ url: URL, read: (URL) throws -> Value) throws -> Value {
        let hasScope = url.startAccessingSecurityScopedResource()
        defer { if hasScope { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Value, any Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            result = Result { try read(file) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw WorkspaceMigrationError.unreadableFile }
        return try result.get()
    }

    package static func readLocal(_ file: URL, maximumSize: Int) throws -> Data {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw WorkspaceMigrationError.unreadableFile
        }
        guard let size = values.fileSize, size <= maximumSize else { throw WorkspaceMigrationError.oversizedFile }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumSize + 1) ?? Data()
        guard data.count <= maximumSize else { throw WorkspaceMigrationError.oversizedFile }
        return data
    }

    package static func bookmarks(_ url: URL) throws -> BookmarkImport {
        try bookmarks(
            read(url, maximumSize: BookmarkImport.maximumFileSize), fileExtension: url.pathExtension.lowercased())
    }

    #if os(iOS)
        static func history(_ url: URL, now: Date) throws -> WebKitHistory.HistoryImport {
            if url.pathExtension.lowercased() == "json" {
                let data = try read(url, maximumSize: BrowserHistoryImport.maximumJSONSize)
                return try WebKitHistory.HistoryImport(json: data, now: now)
            }
            return try coordinateRead(url) { try WebKitHistory.HistoryImport(database: $0, now: now) }
        }

        static func cookies(_ url: URL, now: Date) throws -> WebKitCookieImport {
            let source: BrowserCookieImport
            if url.pathExtension.lowercased() == "json" {
                let data = try read(url, maximumSize: BrowserCookieImport.maximumJSONSize)
                source = try BrowserCookieImport(json: data, now: now)
            } else {
                source = try coordinateRead(url) { try BrowserCookieImport(database: $0, now: now) }
            }
            return WebKitCookieImport(source, now: now)
        }
    #endif

    package static func bookmarks(_ data: Data, fileExtension: String) throws -> BookmarkImport {
        guard data.count <= BookmarkImport.maximumFileSize else { throw WorkspaceMigrationError.oversizedFile }
        switch fileExtension {
        case "md", "markdown":
            return try BookmarkImport(markdown: data) { line in
                let text = try AttributedString(
                    markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
                var link: URL?
                var title = ""
                var links = [(URL, String)]()
                for run in text.runs {
                    if run.link != link {
                        if let link { links.append((link, title)) }
                        link = run.link
                        title = ""
                    }
                    if link != nil { title += String(text[run.range].characters) }
                }
                if let link { links.append((link, title)) }
                return links
            }
        case "json":
            return try BookmarkImport.chromium(data)
        case "plist":
            return try BookmarkImport.safari(data)
        default:
            return try BookmarkImport(html: data) { body in
                let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
                let document = body.withCString {
                    htmlReadMemory($0, Int32(body.utf8.count), nil, "UTF-8", Int32(options))
                }
                guard let document else { throw WorkspaceMigrationError.invalidBookmarks }
                let owner = BookmarkDocument(document)
                guard let root = xmlDocGetRootElement(owner.document) else {
                    throw WorkspaceMigrationError.invalidBookmarks
                }
                return BookmarkNode(document: owner, node: root)
            }
        }
    }
}

private final class BookmarkDocument {
    let document: xmlDocPtr

    init(_ document: xmlDocPtr) { self.document = document }
    deinit { xmlFreeDoc(document) }
}

private struct BookmarkNode: BookmarkHTMLNode {
    let document: BookmarkDocument
    let node: xmlNodePtr

    var bookmarkName: String? { node.pointee.name.map { String(cString: $0) } }
    var bookmarkText: String { read(xmlNodeGetContent(node)) }
    var bookmarkHref: String { read(xmlGetProp(node, "href")) }

    var bookmarkChildren: [Self] {
        var children: [Self] = []
        var child = node.pointee.children
        while let current = child {
            if current.pointee.type == XML_ELEMENT_NODE {
                children.append(Self(document: document, node: current))
            }
            child = current.pointee.next
        }
        return children
    }

    private func read(_ text: UnsafeMutablePointer<xmlChar>?) -> String {
        guard let text else { return "" }
        defer { xmlFree(text) }
        return String(cString: text)
    }
}
