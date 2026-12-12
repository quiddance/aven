import Foundation
#if canImport(FoundationXML)
    import FoundationXML
#endif

public enum LiveFeedError: Error {
    case invalid, tooLarge
}

public enum LiveFeedParser {
    public static let maximumBytes = 2 * 1024 * 1024

    public static func parse(_ data: Data, source: URL) throws -> [LiveFolderItem] {
        guard data.count <= maximumBytes else { throw LiveFeedError.tooLarge }
        // Feeds never need a DTD; reject internal entities as well as external entity loading.
        guard !String(decoding: data.filter { $0 != 0 }, as: UTF8.self).localizedCaseInsensitiveContains("<!DOCTYPE")
        else {
            throw LiveFeedError.invalid
        }
        let delegate = FeedDocument(source: source)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.recognized, !delegate.invalid else { throw LiveFeedError.invalid }
        return delegate.items
    }
}

private final class FeedDocument: NSObject, XMLParserDelegate {
    let source: URL
    var items = [LiveFolderItem]()
    var recognized = false
    var invalid = false
    private var stack = [String]()
    private var bases = [URL]()
    private var entryDepth: Int?
    private var values = [String: String]()
    private var address: String?
    private var permalink = true

    init(source: URL) { self.source = source }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes: [String: String]
    ) {
        stack.append(elementName)
        let base = bases.last ?? source
        bases.append(attributes["xml:base"].flatMap { URL(string: $0, relativeTo: base)?.absoluteURL } ?? base)
        if stack.count == 1 { recognized = ["rss", "feed", "RDF"].contains(elementName) }
        guard stack.count <= 64, items.count < 1000 else { invalid = true; parser.abortParsing(); return }
        if entryDepth == nil, ["item", "entry"].contains(elementName) {
            entryDepth = stack.count
            values = [:]
            address = nil
            permalink = true
        } else if let depth = entryDepth, stack.count == depth + 1 {
            if elementName == "guid" { permalink = attributes["isPermaLink"]?.lowercased() != "false" }
            if elementName == "link", address == nil,
                attributes["rel"] == nil || attributes["rel"] == "alternate",
                let href = attributes["href"]
            {
                address = URL(string: href, relativeTo: bases.last)?.absoluteURL.absoluteString
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { append(string) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { append(String(decoding: data, as: UTF8.self)) }

    private func append(_ string: String) {
        guard let depth = entryDepth, stack.count > depth else { return }
        let field = stack[depth]
        guard ["title", "link", "guid", "id", "description"].contains(field) else { return }
        values[field, default: ""] += String(string.prefix(4096))
        if values[field, default: ""].utf8.count > 8192 { invalid = true }
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        if let depth = entryDepth, stack.count == depth {
            let link = address ?? trimmed("link") ?? (permalink ? trimmed("guid") : nil)
            if let link, let url = URL(string: link, relativeTo: bases.last)?.absoluteURL,
                LiveFolderSource.acceptsURL(url)
            {
                let title = trimmed("title") ?? url.host ?? "Feed item"
                let identity = trimmed("id") ?? trimmed("guid") ?? url.absoluteString
                let item = LiveFolderItem(
                    key: source.absoluteString + "#" + identity, url: url,
                    title: String(title.prefix(512)), reasons: [source.host ?? "Feed"])
                if item.isValid { items.append(item) } else { invalid = true }
            }
            entryDepth = nil
        }
        stack.removeLast()
        bases.removeLast()
    }

    private func trimmed(_ key: String) -> String? {
        let value = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }
}
