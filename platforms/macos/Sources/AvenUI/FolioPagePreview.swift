#if AVEN_FOLIO
    import AppKit
    import ImageIO

    struct FolioPagePreview: Sendable {
        let title: String?
        let summary: String?
        let image: URL?

        // Inspect only the head of the cookie-free response. Never mount a web view
        // or run the destination's scripts just to paste a URL.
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
            let image = fields["og:image:secure_url"] ?? fields["og:image"] ?? fields["twitter:image"]
            let artwork = image.flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }.flatMap { url -> URL? in
                guard FolioLinkCache.allowed(url),
                    url.scheme == "https" || (base.scheme == "http" && url.host == base.host && url.port == base.port)
                else { return nil }
                return url
            }
            return Self(
                title: title.map { String($0.prefix(200)) }, summary: summary.map { String($0.prefix(320)) },
                image: artwork)
        }

        static func thumbnail(_ response: (Data, HTTPURLResponse)?) async -> Data? {
            guard let (data, headers) = response, (200..<300).contains(headers.statusCode),
                headers.mimeType?.hasPrefix("image/") == true, let final = headers.url, FolioLinkCache.allowed(final),
                let source = CGImageSourceCreateWithData(data as CFData, nil),
                let frame = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1024,
                    ] as CFDictionary)
            else { return nil }
            return NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])
        }
    }
#endif
