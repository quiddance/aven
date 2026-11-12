import AvenBridge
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
}

public struct ContentBlockingPreferences: Codable, Equatable, Sendable {
    public var blockAds = true
    public var blockTrackers = true
    public var exceptions: [SiteBlockingException] = []
    public init() {}

    private enum CodingKeys: CodingKey { case blockAds, blockTrackers, exceptions }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        blockAds = (try? values.decode(Bool.self, forKey: .blockAds)) ?? true
        blockTrackers = (try? values.decode(Bool.self, forKey: .blockTrackers)) ?? true
        let saved = (try? values.decode([SiteBlockingException].self, forKey: .exceptions)) ?? []
        var hosts = Set<String>()
        exceptions = saved.compactMap { rule in
            guard let host = SiteBlockingException.normalizedHost(rule.host),
                rule.allowAds || rule.allowTrackers, hosts.insert(host).inserted
            else { return nil }
            return SiteBlockingException(host: host, allowAds: rule.allowAds, allowTrackers: rule.allowTrackers)
        }
    }

    public func exception(for host: String) -> SiteBlockingException {
        exceptions.first { $0.host == host } ?? SiteBlockingException(host: host)
    }
}

extension AvenStore {
    public func setSiteBlockingException(_ rule: SiteBlockingException) throws {
        guard let host = SiteBlockingException.normalizedHost(rule.host) else { throw WorkspaceError.invalid }
        updatePreferences {
            $0.contentBlocking.exceptions.removeAll { $0.host == host }
            if rule.allowAds || rule.allowTrackers {
                $0.contentBlocking.exceptions.append(
                    SiteBlockingException(host: host, allowAds: rule.allowAds, allowTrackers: rule.allowTrackers))
            }
        }
    }

    public func removeSiteBlockingException(_ host: String) {
        updatePreferences { $0.contentBlocking.exceptions.removeAll { $0.host == host } }
    }

    func refreshContentBlocking() {
        let settings = preferences.contentBlocking
        let exceptions = Dictionary(
            uniqueKeysWithValues: settings.exceptions.map {
                ($0.host, NSNumber(value: ($0.allowAds ? 1 : 0) | ($0.allowTrackers ? 2 : 0)))
            })
        engine?.setContentBlockingAds(settings.blockAds, trackers: settings.blockTrackers, exceptions: exceptions)
    }
}
