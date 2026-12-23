import Foundation

public final class AuxiliarySessions<PageID: Equatable> {
    public enum Close {
        case unavailable, closeChild(UUID), approve(UUID)
    }

    private struct PendingClose {
        let id = UUID()
        let page: PageID?
        var approved = false
    }

    private var kinds: [UUID: AuxiliarySessionKind] = [:]
    private var pending: [UUID: PendingClose] = [:]
    public private(set) var quickViewID: UUID?

    public init() {}

    public func register(_ id: UUID, kind: AuxiliarySessionKind) -> Bool {
        guard kinds[id] == nil, !kind.isQuickView || quickViewID == nil else { return false }
        kinds[id] = kind
        if kind.isQuickView { quickViewID = id }
        return true
    }

    public func owner(of id: UUID?) -> UUID? {
        guard let id, let kind = kinds[id] else { return id }
        return kind.owner(of: id)
    }

    func hasQuickView(for source: UUID) -> Bool {
        kinds.values.contains { $0.isQuickView && $0.sourceID == source }
    }

    public func suspendQuickView(_ id: UUID) {
        if quickViewID == id { quickViewID = nil }
    }

    public func resumeQuickView(_ id: UUID) -> Bool {
        guard quickViewID == nil, kinds[id]?.isQuickView == true else { return false }
        quickViewID = id
        return true
    }

    public func isClosing(_ id: UUID) -> Bool { pending[id] != nil }

    package func matchesClose(_ token: UUID, session: UUID, page: PageID) -> Bool {
        guard let request = pending[session] else { return false }
        return request.id == token && request.page == page && !request.approved
    }

    public func requestClose(_ id: UUID, page: PageID?) -> Close {
        guard kinds[id] != nil, pending[id] == nil else { return .unavailable }
        if let child = quickViewID, child != id, kinds[child]?.sourceID == id { return .closeChild(child) }
        let request = PendingClose(page: page)
        pending[id] = request
        return .approve(request.id)
    }

    public func approveClose(_ request: UUID, session: UUID, allowed: Bool, page: PageID?) -> Bool {
        guard let current = pending[session], current.id == request, !current.approved else { return false }
        guard allowed, current.page == page else {
            pending.removeValue(forKey: session)
            return false
        }
        pending[session]?.approved = true
        return true
    }

    public func commitClose(_ request: UUID, session: UUID, page: PageID?) -> Bool {
        guard let current = pending[session], current.id == request, current.approved else { return false }
        guard current.page == page else {
            pending.removeValue(forKey: session)
            return false
        }
        remove(session)
        return true
    }

    public func remove(_ id: UUID) {
        kinds.removeValue(forKey: id)
        pending.removeValue(forKey: id)
        if quickViewID == id { quickViewID = nil }
    }

    public func shutdown() {
        kinds.removeAll()
        pending.removeAll()
        quickViewID = nil
    }
}
