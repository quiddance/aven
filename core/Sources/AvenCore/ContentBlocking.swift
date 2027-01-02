import LoricaPreferences

public typealias SiteBlockingException = LoricaPreferences.SiteBlockingException
public typealias ContentBlockingPreferences = LoricaPreferences.ContentBlockingPreferences

extension SiteBlockingException {
    package func normalized() throws -> Self {
        guard let host = Self.normalizedHost(host) else { throw WorkspaceError.invalid }
        return Self(host: host, allowAds: allowAds, allowTrackers: allowTrackers)
    }
}
