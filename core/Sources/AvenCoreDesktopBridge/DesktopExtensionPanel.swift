import AvenCore

// The native owner compares live renderer identities. No page handles cross the ABI.
@c(aven_core_extension_panel_toggle)
public func desktopExtensionPanelToggle(
    _ id: UnsafePointer<CChar>?, _ current: Int32, _ ownsPanel: Int32, _ openID: UnsafePointer<CChar>?
) -> Int32 {
    guard let id, let key = String(validatingCString: id) else { return 0 }
    return ExtensionPanelDecision.resolve(
        key, current: current == 1, ownsPanel: ownsPanel == 1,
        openID: openID.flatMap { String(validatingCString: $0) }
    ).rawValue
}
