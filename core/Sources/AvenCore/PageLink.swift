import Foundation

extension AvenTab {
    package var canCopyPageLink: Bool { folioID == nil && pendingWebNavigation != true }
}

enum PageLink {
    // Matching search results can ignore these fields even when a link is unsafe to rewrite.
    static func isTrackingParameter(_ name: String) -> Bool {
        name.hasPrefix("utm_") || name == "fbclid" || name == "gclid"
    }

    // Copied from Lorica src/protected.txt. The Rust bridge checks the full catalog
    // for drift so Copy Clean Link also works on platforms without the matcher.
    private static let protectedParameters = """
        sig signature oauth_signature hmac hash token access_token id_token
        key-pair-id policy expires code state samlrequest samlresponse sigalg jwt
        auth authorization signed lsig hdnts hdnea x-amz-* x-goog-* *_signature *-signature *_sig
        client_id redirect_uri response_type code_challenge nonce relaystate session_state
        checkout payment unsubscribe download x-ms-signature access_key api_key
        *_token *-token *-sig
        """
        .split(whereSeparator: \.isWhitespace)

    static func isProtectedParameter(_ name: String) -> Bool {
        protectedParameters.contains { pattern in
            if pattern.last == "*" { return name.hasPrefix(pattern.dropLast()) }
            if pattern.first == "*" { return name.hasSuffix(pattern.dropFirst()) }
            return name == pattern
        }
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
