import Foundation

extension AvenTab {
    package var canCopyPageLink: Bool { folioID == nil && pendingWebNavigation != true }
}

enum PageLink {
    // Matching search results can ignore these fields even when a link is unsafe to rewrite.
    static func isTrackingParameter(_ name: String) -> Bool {
        name.hasPrefix("utm_") || name == "fbclid" || name == "gclid"
    }

    private static let protectedNames: Set<String> = [
        "sig", "signature", "oauth_signature", "hmac", "hash", "token", "access_token", "id_token",
        "key-pair-id", "policy", "expires", "code", "state", "samlrequest", "samlresponse", "sigalg", "jwt",
        "auth", "authorization", "signed", "lsig", "hdnts", "hdnea",
    ]

    static func isProtectedParameter(_ name: String) -> Bool {
        protectedNames.contains(name) || name.hasPrefix("x-amz-") || name.hasPrefix("x-goog-")
            || name.hasSuffix("_signature") || name.hasSuffix("-signature") || name.hasSuffix("_sig")
    }

    static func clean(_ address: URL) -> String {
        let original = address.absoluteString
        guard let scheme = address.scheme?.lowercased(), scheme == "http" || scheme == "https",
            address.host?.isEmpty == false, address.user == nil, address.password == nil
        else { return original }

        // Edit only delimited query fields. Rebuilding the URL could change escaping or a fragment.
        let end = original.firstIndex(of: "#") ?? original.endIndex
        guard let start = original[..<end].firstIndex(of: "?") else { return original }
        let query = original[original.index(after: start)..<end]
        guard !query.contains(";"), !query.contains("?") else { return original }
        var kept: [Substring] = []
        var removed = false
        for field in query.split(separator: "&", omittingEmptySubsequences: false) {
            let key = field.prefix { $0 != "=" }
            guard !key.isEmpty, !key.contains("%") else { return original }
            let name = key.lowercased()
            guard !isProtectedParameter(name) else { return original }
            if isTrackingParameter(name) {
                removed = true
            } else {
                kept.append(field)
            }
        }
        guard removed else { return original }
        let replacement = kept.isEmpty ? "" : "?" + kept.joined(separator: "&")
        return original.replacingCharacters(in: start..<end, with: replacement)
    }
}
