#if canImport(CoreFoundation)
    import CoreFoundation
#endif
import Foundation

/// A detached listing. Never retain preference dictionaries, package paths or
/// settings in the review. The platform can resolve its own preview artwork.
package struct ChromiumExtensionMetadata: Sendable {
    package let id: String
    package let name: String
    package let disabled: Bool
    package let storeEligible: Bool
    package let stateKnown: Bool

    package var listingName: String {
        guard name.utf8.count <= 512, !name.contains("://"), !name.contains("?"),
            name.rangeOfCharacter(from: .controlCharacters) == nil
        else { return id }
        return name
    }

    /// Call in source order so newer metadata wins for each identifier.
    @discardableResult
    package static func merge(_ data: Data, into settings: inout [String: [String: Any]]) -> Bool {
        guard let entries = entries(in: data) else { return false }
        settings.merge(entries) { _, newer in newer }
        return true
    }

    static func entries(in data: Data) -> [String: [String: Any]]? {
        guard data.count <= 16 * 1024 * 1024,
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        guard let extensions = root["extensions"] else { return [:] }
        guard let dictionary = extensions as? [String: Any] else { return nil }
        guard let settings = dictionary["settings"] else { return [:] }
        guard let entries = settings as? [String: [String: Any]],
            entries.count <= 1024
        else { return nil }
        return entries
    }

    package static func listings(_ settings: [String: [String: Any]]) -> [Self] {
        settings.keys.sorted().compactMap { id in
            guard validID(id), let info = settings[id], let manifest = info["manifest"] as? [String: Any],
                manifest["theme"] == nil, manifest["app"] == nil, info["location"] as? Int != 5
            else { return nil }
            let raw = (manifest["name"] as? String ?? id).trimmingCharacters(in: .whitespacesAndNewlines)
            let name = raw.isEmpty || raw.hasPrefix("__MSG_") ? id : String(raw.prefix(256))
            let updateURL = manifest["update_url"] as? String
            let compatibleUpdate =
                updateURL.map { value in
                    guard let url = URL(string: value) else { return false }
                    return url.scheme == "https" && url.host == "clients2.google.com"
                } ?? true
            let store = info["from_webstore"] as? Bool == true && compatibleUpdate
            let location = info["location"] as? Int
            let allowedLocation = location == 1
            let reasons = info["disable_reasons"]
            // Keep the Mac installer's existing disabled flag, even for malformed
            // input. A source status label additionally requires valid metadata.
            let disabled =
                (reasons as? Int ?? 0) != 0 || (reasons as? [Any])?.isEmpty == false || info["state"] as? Int == 0
            return Self(
                id: id, name: name, disabled: disabled, storeEligible: store && allowedLocation,
                stateKnown: knownStatus(state: info["state"], reasons: reasons))
        }
    }

    private static func knownStatus(state: Any?, reasons: Any?) -> Bool {
        if let state {
            guard let value = unsignedNumber(state), value <= 1 else { return false }
        }
        guard let reasons else { return state != nil }
        if let list = reasons as? [Any] {
            return list.allSatisfy { (unsignedNumber($0) ?? 0) > 0 }
        }
        return unsignedNumber(reasons) != nil
    }

    private static func unsignedNumber(_ value: Any) -> UInt32? {
        guard let number = value as? NSNumber else { return nil }
        // JSON booleans bridge to NSNumber and otherwise pass as zero or one.
        #if canImport(CoreFoundation)
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return UInt32(exactly: number)
        #else
            guard let data = try? JSONSerialization.data(withJSONObject: [number]) else { return nil }
            return try? JSONDecoder().decode([UInt32].self, from: data).first
        #endif
    }

    private static func validID(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (97...112).contains($0) }
    }
}
