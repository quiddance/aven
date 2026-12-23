import Foundation

public enum NavigationInput: Equatable {
    case page(URL)
    case search(URL)
    case application(URL, handler: URL)

    public static func withoutCredentials(_ url: URL) -> URL {
        let scheme = url.scheme?.lowercased()
        if scheme == "view-source", let inner = URL(string: String(url.absoluteString.dropFirst("view-source:".count)))
        {
            let safe = withoutCredentials(inner)
            return safe == inner ? url : URL(string: "view-source:" + safe.absoluteString) ?? safe
        }
        guard scheme == "http" || scheme == "https",
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.user != nil || parts.password != nil
        else { return url }
        parts.user = nil
        parts.password = nil
        return parts.url ?? URL(string: "about:blank")!
    }

    public static func isAllowed(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        if ["https", "http", "chrome", "chrome-untrusted", "devtools"].contains(scheme) {
            return url.host?.isEmpty == false
        }
        if scheme == "file" {
            #if os(Windows)
                // Foundation's filesystem path can start with the drive letter.
                // Check the URL form when validating saved local tabs.
                if url.absoluteString.hasPrefix("file:///") {
                    let path = url.absoluteString.dropFirst(8)
                    if let drive = path.first, drive.isASCII, drive.isLetter, path.dropFirst().hasPrefix(":/") {
                        return true
                    }
                }
            #endif
            return url.path.hasPrefix("/")
        }
        if scheme == "view-source", let source = URL(string: String(url.absoluteString.dropFirst("view-source:".count)))
        {
            return ["http", "https", "file"].contains(source.scheme?.lowercased() ?? "") && isAllowed(source)
        }
        return url.absoluteString == "about:blank"
    }

    public static func resolve(
        _ text: String,
        searchEngine: SearchEngine = .duckDuckGo,
        applicationForURL: (URL) -> URL?
    ) -> NavigationInput? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var containsSchemelessPassword = false
        if !text.contains("://"), !text.contains(where: \.isWhitespace) {
            let authority = String(text.prefix { !"/?#".contains($0) }).lowercased()
            let octets =
                authority.split(separator: ":", maxSplits: 1).first?.split(
                    separator: ".", omittingEmptySubsequences: false) ?? []
            let ipv4 = octets.count == 4 && octets.allSatisfy { Int($0).map { (0...255).contains($0) } == true }
            let local =
                authority == "localhost" || authority.hasPrefix("localhost:") || authority.hasPrefix("[")
                || ipv4
            if authority.contains(".") || local,
                let url = URL(string: (local ? "http://" : "https://") + text), isAllowed(url)
            {
                if url.user == nil && url.password == nil { return .page(url) }
                containsSchemelessPassword = url.password != nil
            }
        }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased() {
            if isAllowed(url) { return .page(url) }
            if [
                "javascript", "data", "vbscript", "http", "https", "chrome", "chrome-untrusted", "devtools", "file",
                "view-source", "about",
            ].contains(scheme) {
                return nil
            }
            if let handler = applicationForURL(url) { return .application(url, handler: handler) }
            if text.contains("://") { return nil }
        }
        return containsSchemelessPassword ? nil : .search(searchEngine.url(text))
    }
}
