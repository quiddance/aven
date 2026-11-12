import AvenCore
import AvenBridge
import Foundation

public typealias SiteBlockingException = AvenCore.SiteBlockingException
public typealias ContentBlockingPreferences = AvenCore.ContentBlockingPreferences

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
