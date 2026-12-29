import Foundation

public struct SiteBlockingException: Codable, Equatable, Identifiable, Sendable {
    public var host: String
    public var allowAds = false
    public var allowTrackers = false
    public var id: String { host }

    public init(host: String, allowAds: Bool = false, allowTrackers: Bool = false) {
        self.host = host
        self.allowAds = allowAds
        self.allowTrackers = allowTrackers
    }

    public static func normalizedHost(_ input: String) -> String? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !input.contains(where: { $0.isWhitespace }),
            let url = URL(string: input.contains("://") ? input : "https://" + input),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil,
            let host = url.host?.lowercased(), !host.isEmpty
        else { return nil }
        if host.contains(":") { return host.hasPrefix("[") ? host : "[\(host)]" }
        let normalized = host.hasSuffix(".") ? String(host.dropLast()) : host
        guard !normalized.isEmpty, !normalized.contains(".."),
            normalized.range(of: "^[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?$", options: .regularExpression) != nil
        else { return nil }
        return normalized
    }

    package func normalized() throws -> Self {
        guard let host = Self.normalizedHost(host) else { throw WorkspaceError.invalid }
        return Self(host: host, allowAds: allowAds, allowTrackers: allowTrackers)
    }
}

public struct ContentBlockingPreferences: Codable, Equatable, Sendable {
    public var blockAds = true
    public var blockTrackers = true
    public var hideElements = true
    public var germany = false
    public var italy = false
    public var china = false
    public var dutch = false
    public var portuguese = false
    public var spanish = false
    public var cookieBanners = false

    /// Keep the previously assigned feed bits stable across native adapters.
    package var selectedLists: UInt8 {
        var mask: UInt8 = (germany ? 1 : 0) | (italy ? 8 : 0) | (cookieBanners ? 2 : 0)
        if china { mask |= 16 }
        if dutch { mask |= 32 }
        if portuguese { mask |= 64 }
        if spanish { mask |= 128 }
        return mask
    }
    public var exceptions: [SiteBlockingException] = []
    public init() {}

    private enum CodingKeys: CodingKey {
        case blockAds, blockTrackers, hideElements, exceptions, germany, italy, cookieBanners
        case china, dutch, portuguese, spanish
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        blockAds = (try? values.decode(Bool.self, forKey: .blockAds)) ?? true
        blockTrackers = (try? values.decode(Bool.self, forKey: .blockTrackers)) ?? true
        hideElements = (try? values.decode(Bool.self, forKey: .hideElements)) ?? true
        germany = (try? values.decode(Bool.self, forKey: .germany)) ?? false
        italy = (try? values.decode(Bool.self, forKey: .italy)) ?? false
        china = (try? values.decode(Bool.self, forKey: .china)) ?? false
        dutch = (try? values.decode(Bool.self, forKey: .dutch)) ?? false
        portuguese = (try? values.decode(Bool.self, forKey: .portuguese)) ?? false
        spanish = (try? values.decode(Bool.self, forKey: .spanish)) ?? false
        cookieBanners = (try? values.decode(Bool.self, forKey: .cookieBanners)) ?? false
        let saved = (try? values.decode([SiteBlockingException].self, forKey: .exceptions)) ?? []
        var hosts = Set<String>()
        exceptions = saved.compactMap { rule in
            guard let host = SiteBlockingException.normalizedHost(rule.host),
                rule.allowAds || rule.allowTrackers, hosts.insert(host).inserted
            else { return nil }
            return SiteBlockingException(host: host, allowAds: rule.allowAds, allowTrackers: rule.allowTrackers)
        }
    }

    /// A host override can relax an enabled category, never enable a global opt-out.
    package mutating func setProtection(_ enabled: Bool, for host: String) {
        var rule = exception(for: host)
        if blockAds || cookieBanners { rule.allowAds = !enabled }
        if blockTrackers { rule.allowTrackers = !enabled }
        replaceException(rule)
    }

    package mutating func useStandardProtection() {
        blockAds = true
        blockTrackers = true
        hideElements = true
        cookieBanners = false
    }

    public func exception(for host: String) -> SiteBlockingException {
        exceptions.first { $0.host == host } ?? SiteBlockingException(host: host)
    }

    package mutating func replaceException(_ rule: SiteBlockingException) {
        removeException(rule.host)
        if rule.allowAds || rule.allowTrackers { exceptions.append(rule) }
    }

    package mutating func removeException(_ host: String) {
        exceptions.removeAll { $0.host == host }
    }

    package var engineExceptions: [String: Int] {
        Dictionary(
            uniqueKeysWithValues: exceptions.map {
                ($0.host, ($0.allowAds ? 1 : 0) | ($0.allowTrackers ? 2 : 0))
            })
    }

    package func newException(for host: String) -> SiteBlockingException? {
        let current = exception(for: host)
        guard !current.allowAds, !current.allowTrackers else { return nil }
        return SiteBlockingException(host: host, allowAds: true, allowTrackers: true)
    }
}
