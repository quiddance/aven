import Foundation

public enum WebsiteProfile {
    public static func allowsAssignment(for host: String) -> Bool {
        // The Web Store manages installations in the profile that opened it.
        host != "chromewebstore.google.com"
    }

    public static func host(of url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            let host = url.host(percentEncoded: false)?.lowercased()
        else { return nil }
        let normalized = host.hasSuffix(".") ? String(host.dropLast()) : host
        guard !normalized.isEmpty else { return nil }
        return normalized.contains(":") ? "[\(normalized)]" : normalized
    }

    public static func host(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
            let url = URL(string: text.contains("://") ? text : "https://" + text),
            url.user == nil, url.password == nil
        else { return nil }
        return host(of: url)
    }
}
