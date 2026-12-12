import AvenCore
import AvenBridge
import Foundation

public typealias SiteBlockingException = AvenCore.SiteBlockingException
public typealias ContentBlockingPreferences = AvenCore.ContentBlockingPreferences

extension AvenStore {
    public func setSiteBlockingException(_ rule: SiteBlockingException) throws {
        let normalized = try rule.normalized()
        updatePreferences { $0.contentBlocking.replaceException(normalized) }
    }

    public func removeSiteBlockingException(_ host: String) {
        updatePreferences { $0.contentBlocking.removeException(host) }
    }

    func refreshContentBlocking() {
        let settings = preferences.contentBlocking
        let exceptions = settings.engineExceptions.mapValues(NSNumber.init(value:))
        engine?.setContentBlockingAds(settings.blockAds, trackers: settings.blockTrackers, exceptions: exceptions)
    }
}
