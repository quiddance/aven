#if AVEN_FOLIO
    import AppKit

    struct FolioPagePreview: Sendable {
        let title: String?
        let summary: String?

        // Inspect only the head of the cookie-free response.
        static func read(_ response: (Data, HTTPURLResponse)?) async -> Self? {
            guard let (data, headers) = response, (200..<300).contains(headers.statusCode),
                let base = headers.url, FolioLinkCache.allowed(base),
                ["text/html", "application/xhtml+xml"].contains(headers.mimeType ?? "")
            else { return nil }
            let prefix = String(decoding: data.prefix(256 * 1024), as: UTF8.self)
            let head =
                prefix.range(of: "</head", options: .caseInsensitive).map { String(prefix[..<$0.lowerBound]) } ?? prefix
            guard head.range(of: "<!ENTITY", options: .caseInsensitive) == nil,
                let doc = try? XMLDocument(
                    xmlString: head + "</head></html>", options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
            else { return nil }
            func clean(_ value: String?) -> String? {
                guard let value else { return nil }
                let text = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                return text.isEmpty ? nil : text
            }
            var fields = [String: String]()
            for case let node as XMLElement in (try? doc.nodes(forXPath: "//head/meta")) ?? [] {
                guard
                    let key = (node.attribute(forName: "property") ?? node.attribute(forName: "name"))?.stringValue?
                        .lowercased(),
                    fields[key] == nil, let value = clean(node.attribute(forName: "content")?.stringValue)
                else { continue }
                fields[key] = value
            }
            let title =
                fields["og:title"] ?? fields["twitter:title"]
                ?? clean((try? doc.nodes(forXPath: "//head/title"))?.first?.stringValue)
            let summary = fields["og:description"] ?? fields["twitter:description"] ?? fields["description"]
            return Self(
                title: title.map { String($0.prefix(200)) }, summary: summary.map { String($0.prefix(320)) })
        }
    }
#endif
