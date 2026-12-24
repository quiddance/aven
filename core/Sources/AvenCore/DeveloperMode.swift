import Foundation

/// The caller owns the optional override for the lifetime of one live tab.
/// This presentation default never grants inspection or network access.
public enum DeveloperMode {
    public static func enabled(for url: URL, override: Bool?) -> Bool {
        override ?? isLocalDevelopmentURL(url)
    }

    public static func isLocalDevelopmentURL(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            let host = url.host(percentEncoded: false)?.lowercased()
        else { return false }
        let name = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if name == "localhost" || name.hasSuffix(".localhost") { return true }
        if host.contains(":") {
            // URL validates the bracketed IPv6 literal. Allow expanded and
            // compressed spellings of ::1, excluding scoped and mapped hosts.
            let address = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            return address.last == "1"
                && address.dropLast().allSatisfy { $0 == "0" || $0 == ":" }
        }
        let octets = name.split(separator: ".", omittingEmptySubsequences: false)
        return octets.count == 4 && octets.first == "127"
            && octets.allSatisfy { octet in UInt8(octet).map { String($0) } == String(octet) }
    }
}
