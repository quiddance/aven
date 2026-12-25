import AvenBridge
import AvenCore
import WebKit

/// Native endpoints own their snapshots and authorize transfers within one scope.
@MainActor
final class NativeProfileAdapter: ProfileEngineAdapter {
    let replica: ProfileReplica
    let host: String
    private let endpoint: AVProfileCookieReplica

    init(replica: ProfileReplica, host: String, endpoint: AVProfileCookieReplica) {
        self.replica = replica
        self.host = host
        self.endpoint = endpoint
    }

    func scan(_ reply: @escaping (ProfileCookieSnapshot?) -> Void) {
        endpoint.scan { revision, versions, policies, excluded in
            guard revision > 0, versions.keys.allSatisfy({ policies[$0] != nil }) else { reply(nil); return }
            reply(
                ProfileCookieSnapshot(
                    revision: revision, versions: versions, policies: policies, excluded: Set(excluded)))
        }
    }

    func apply(
        key: String, revision: UInt, source: ProfileEngineAdapter?, sourceRevision: UInt,
        reply: @escaping (Bool) -> Void
    ) {
        let origin = source as? NativeProfileAdapter
        guard source == nil || (origin?.replica.profile == replica.profile && origin?.host == host)
        else { reply(false); return }
        endpoint.apply(
            key: key, revision: revision, source: origin?.endpoint, sourceRevision: sourceRevision, reply: reply)
    }

    func discardSnapshot() { endpoint.discardSnapshot() }
    func invalidate() { endpoint.invalidate() }
}

extension LocalProfiles {
    func session(
        profile: UUID, host: String, store: WKWebsiteDataStore, engine: AVEngine,
        allowed: @escaping () -> Bool
    ) -> ProfileCookieSession? {
        guard let connect = engine.connectReplicas, let identifier = webKitStoreID(profile),
            store.identifier == identifier || !store.isPersistent
        else { return nil }
        return session(profile: profile, host: host, allowed: allowed) { bindings, changed, reply in
            guard let webKit = bindings[.webKit], store.identifier == webKit.store || !store.isPersistent else {
                reply([])
                return
            }
            connect(
                profile.uuidString, host, store,
                { name, key in
                    if let engine = BrowserEngine(rawValue: name) { changed(engine, key) }
                }
            ) { endpoints in
                var adapters: [NativeProfileAdapter] = []
                for (name, endpoint) in endpoints {
                    guard let engine = BrowserEngine(rawValue: name), let replica = bindings[engine] else {
                        endpoints.values.forEach { $0.invalidate() }
                        reply([])
                        return
                    }
                    adapters.append(NativeProfileAdapter(replica: replica, host: host, endpoint: endpoint))
                }
                reply(adapters)
            }
        }
    }
}
