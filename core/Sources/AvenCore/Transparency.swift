import Foundation

extension BrowserPreferences {
    package func siteTransparencyRule(for host: String) -> SiteTransparencyRule? {
        siteTransparencyRules.filter { host == $0.host || host.hasSuffix("." + $0.host) }
            .max { $0.host.count < $1.host.count }
    }
}

/// A linked pair of complementary hues. No per-element page data is stored.
package struct SiteTint: Equatable, Codable, Sendable {
    package let hue: Double
    package let strength: Double

    package init?(hue: Double, strength: Double) {
        guard (0..<1).contains(hue), (0...1).contains(strength) else { return nil }
        self.hue = hue
        self.strength = strength
    }

    // Transport as a fixed-size comment on the existing site style channel.
    // The renderer consumes it before applying the remaining author CSS.
    package var directive: String? {
        guard Self(hue: hue, strength: strength) != nil, strength > 0 else { return nil }
        let amount = max(1, Int((strength * 255).rounded()))
        func channel(_ offset: Double) -> Int {
            let phase = (hue * 6 + offset).truncatingRemainder(dividingBy: 6)
            return Int((min(1, max(0, abs(phase - 3) - 1)) * 255).rounded())
        }
        return String(format: "/*aven-tint:%02X%02X%02X%02X*/", amount, channel(0), channel(4), channel(2))
    }
}

public struct SiteTransparencyRule: Codable, Equatable, Identifiable, Sendable {
    public var host: String
    public var enabled: Bool
    public var css: String
    package var tint: SiteTint?

    public var cleanup: [String: Bool]
    /// An absent choice keeps pre-existing CSS tied to both transparency switches.
    public var customCSSEnabled: Bool?
    public var hiddenElements: [SiteElementPath]?

    package func editingCSS(transparent: Bool) -> Self {
        var draft = self
        if customCSSEnabled == nil {
            draft.customCSSEnabled = css.isEmpty || appliesCustomCSS(transparent: transparent)
        }
        return draft
    }

    package mutating func hide(_ element: SiteElementPath) -> Bool {
        var hidden = hiddenElements ?? []
        guard hidden.count < 50, !hidden.contains(element) else { return false }
        hidden.append(element)
        hiddenElements = hidden
        return true
    }

    package mutating func restore(_ element: SiteElementPath) {
        hiddenElements?.removeAll { $0 == element }
        if hiddenElements?.isEmpty == true { hiddenElements = nil }
    }

    package func appliesCustomCSS(transparent: Bool) -> Bool {
        !css.isEmpty && (customCSSEnabled ?? (enabled && transparent))
    }

    package func normalized() -> Self? {
        guard let host = Self.normalizedHost(host), hasValidContent else { return nil }
        var copy = self
        copy.host = host
        return copy
    }

    public var id: String { host }

    public init(host: String, enabled: Bool = true, css: String = "", cleanup: [String: Bool] = [:]) {
        self.host = host
        self.enabled = enabled
        self.css = css
        self.cleanup = cleanup
    }

    private enum CodingKeys: String, CodingKey {
        case host, enabled, css, cleanup, customCSSEnabled, hiddenElements, tint
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        host = try values.decode(String.self, forKey: .host)
        enabled = try values.decode(Bool.self, forKey: .enabled)
        css = try values.decode(String.self, forKey: .css)
        if let value = try? values.decode(SiteTint.self, forKey: .tint) {
            tint = SiteTint(hue: value.hue, strength: value.strength)
        }
        cleanup = try values.decodeIfPresent([String: Bool].self, forKey: .cleanup) ?? [:]
        hiddenElements = try? values.decode([SiteElementPath].self, forKey: .hiddenElements)
        if values.contains(.customCSSEnabled) {
            customCSSEnabled = (try? values.decode(Bool.self, forKey: .customCSSEnabled)) ?? false
        }
    }

    package var hasValidContent: Bool {
        css.utf8.count <= 100_000 && cleanup.count <= 256 && (hiddenElements?.count ?? 0) <= 50
            && cleanup.keys.allSatisfy { !$0.isEmpty && $0.utf8.count <= 512 }
    }

    public func cleanupEnabled(_ feature: SiteCleanupFeature, defaultEnabled: Bool) -> Bool {
        if let value = cleanup[feature.preferenceID] ?? cleanup[feature.id] { return value }
        // Older records included the caption in the key; caption edits must preserve the choice.
        return cleanup.first {
            $0.key.components(separatedBy: "$")[0].trimmingCharacters(in: .whitespaces) == feature.preferenceID
        }?.value
            ?? defaultEnabled
    }

    public static func normalizedHost(_ input: String) -> String? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !input.isEmpty, !input.contains(where: { $0.isWhitespace }),
            let parts = URLComponents(string: input.contains("://") ? input : "https://" + input),
            ["http", "https"].contains(parts.scheme), parts.user == nil, parts.password == nil,
            let host = parts.host, !host.isEmpty,
            host.range(of: "^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$", options: .regularExpression) != nil,
            !host.contains("..")
        else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

public struct SiteCleanupFeature: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let css: String
    package init(id: String, css: String) {
        self.id = id
        self.css = css
    }

    public var preferenceID: String { id.components(separatedBy: "$")[0].trimmingCharacters(in: .whitespaces) }

    public var title: String {
        var title = id.components(separatedBy: "$")[0].trimmingCharacters(in: .whitespaces)
        if let dash = title.firstIndex(of: "-") { title = String(title[title.index(after: dash)...]) }
        title = title.replacingOccurrences(of: "-", with: " ")
        if title.lowercased().hasPrefix("no ") { title = "Hide " + title.dropFirst(3) }
        return title.prefix(1).uppercased() + title.dropFirst()
    }

    public var detail: String? {
        guard let separator = id.firstIndex(of: "$") else { return nil }
        return id[id.index(after: separator)...].trimmingCharacters(in: .whitespaces)
    }
}
