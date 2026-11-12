import AvenBridge

extension AvenStore {
    public var mediaTabs: [AvenTab] {
        workspace.spaces.flatMap(\.tabs).filter { tab in
            guard let page = pages[tab.id] else { return false }
            return page.mediaKind != .none
        }
    }
}
