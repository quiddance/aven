import AvenCore
import AvenBridge
import Foundation

public typealias SiteBlockingException = AvenCore.SiteBlockingException
public typealias ContentBlockingPreferences = AvenCore.ContentBlockingPreferences

extension AvenStore {
    #if AVEN_LORICA
        /// Quick View and Glance share the engine but have no Page Actions repair view.
        /// Include background tabs so a link opened in a new tab can still be retried.
        public func canRepairNavigation(_ page: AVPage) -> Bool {
            guard !isPrivate, !page.accessLocked, !(page is StreamingPage),
                let id = UUID(uuidString: page.identifier), engineOwner.pages[id] === page
            else { return false }
            return engineOwner.tab(id) != nil
        }
    #endif

    /// The playback view has its own WebKit policies and no Lorica counters.
    package var protectionPage: AVPage? {
        guard let id = selectedTab?.id, let page = pageForDisplay(id),
            !page.accessLocked, !(page is StreamingPage)
        else { return nil }
        return page
    }

    public func setSiteBlockingException(_ rule: SiteBlockingException) throws {
        let normalized = try rule.normalized()
        guard changeBlocking({ $0.replaceException(normalized) }) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    public func removeSiteBlockingException(_ host: String) {
        if !changeBlocking({ $0.removeException(host) }) {
            error = "Could not remove this site exception."
        }
    }

    /// Use the regular window group's synchronous writer. Revert only this preference
    /// if persistence failed, leaving any concurrent workspace edits intact.
    @discardableResult
    package func changeBlocking(_ edit: (inout ContentBlockingPreferences) -> Void) -> Bool {
        let writer = regularWindows?.primary ?? self
        let failures = writer.workspaceSaveFailures
        let current = preferences.contentBlocking
        var next = current
        edit(&next)
        guard next != current else { return true }
        var updated = workspace
        guard !isPrivate, writer.profileStorageAvailable,
            updated.updateBrowserPreferences({ $0.contentBlocking = next }) != nil
        else { return false }
        workspace = updated
        persist()
        guard writer.workspaceSaveFailures == failures, preferences.contentBlocking == next else {
            applyWorkspace { $0.preferences?.contentBlocking = current }
            return false
        }
        refreshContentBlocking()
        return true
    }

    func refreshContentBlocking() {
        let settings = preferences.contentBlocking
        engine?.setAutomaticHiding?(settings.hideElements)
        let exceptions = settings.engineExceptions.mapValues(NSNumber.init(value:))
        #if AVEN_LORICA
            if let apply = engine?.applyProtection {
                apply(settings.blockAds, settings.blockTrackers, exceptions, settings.selectedLists)
                return
            }
        #endif
        engine?.setContentBlockingAds(settings.blockAds, trackers: settings.blockTrackers, exceptions: exceptions)
    }
}
