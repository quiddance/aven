#if AVEN_MODULES
    import AvenCore
    import Foundation
    import CryptoKit

    /// Eidos owns the control. Its local keys are confined to one account, device and module.
    @MainActor
    enum ModulePreferences {
        static func scope(identity: String, device: String) -> String {
            SHA256.hash(data: Data((identity + "\u{0}" + device).utf8))
                .map { String(format: "%02x", $0) }.joined()
        }
        static func syncService(moduleID: String, work: @escaping BrowserSync.Worker) -> BrowserSync? {
            let owners = ModuleCatalog.entries.filter {
                $0.registration.id == moduleID
                    && $0.registration.capabilities.contains([.accountStatus, .preferences])
            }
            guard owners.count == 1 else { return nil }
            return BrowserSync(
                enabled: { scope in
                    UserDefaults.standard.bool(forKey: "aven.module.\(scope).\(moduleID).sync")
                }, work: work)
        }

        static func enabled(module: ActiveModule, scope: String?) -> [String] {
            guard let scope, module.capabilities.contains(.preferences) else { return [] }
            let prefix = "aven.module.\(scope).\(module.id)."
            return UserDefaults.standard.dictionaryRepresentation().compactMap { key, value in
                guard key.hasPrefix(prefix), value as? Bool == true else { return nil }
                let id = String(key.dropFirst(prefix.count))
                return ModuleCapabilities.validPreference(id) ? id : nil
            }.sorted()
        }
        static func set(module: ActiveModule, scope: String?, key: String, value: Bool) {
            guard let scope, module.capabilities.contains(.preferences), ModuleCapabilities.validPreference(key) else {
                return
            }
            UserDefaults.standard.set(value, forKey: "aven.module.\(scope).\(module.id).\(key)")
        }
    }
#endif
