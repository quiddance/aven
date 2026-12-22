import AvenCore
#if AVEN_MODULES
    import AvenModuleABI
#endif

struct AccountPolicy {
    let origins: HostedAccountOrigins?
    let allowsDevices: (ModuleAccount.Status) -> Bool

    static let identity = AccountPolicy(origins: nil, allowsDevices: { _ in true })
    #if AVEN_MODULES
        static let primary = String(cString: aven_account_configuration_v1().primary)
        static let current: AccountPolicy = {
            guard !primary.isEmpty else { return .identity }
            let config = aven_account_configuration_v1()
            let checkout = String(cString: config.checkout_host)
            let portal = String(cString: config.portal_host)
            return AccountPolicy(
                origins: checkout.isEmpty || portal.isEmpty
                    ? nil : HostedAccountOrigins(checkout: checkout, portal: portal),
                allowsDevices: { aven_account_devices_v1($0 == .entitled ? 1 : 0) == 1 })
        }()
    #else
        static let primary = ""
        static let current = identity
    #endif
}
