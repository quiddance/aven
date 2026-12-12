import Foundation

package struct NetworkRouteLease: Equatable, Sendable {
    package let owner: BrowserNetworkOwner
    package let id: UUID
    package let route: BrowserNetworkRoute
}

package struct NetworkRouteTransition: Equatable, Sendable {
    package let owner: BrowserNetworkOwner
    package let id: UUID
    package let retiring: NetworkRouteLease?
}

// The native adapter must acknowledge socket/factory retirement before commit.
// This model never closes a socket or establishes network enforcement by itself.
package struct NetworkRouteTransitions {
    private struct Pending {
        let ticket: NetworkRouteTransition
        let destination: BrowserNetworkRoute
    }

    private var leases = [BrowserNetworkOwner: NetworkRouteLease]()
    private var pending = [BrowserNetworkOwner: Pending]()

    package init() {}

    package func lease(for owner: BrowserNetworkOwner) -> NetworkRouteLease? { leases[owner] }

    package mutating func begin(
        owner: BrowserNetworkOwner, destination: BrowserNetworkRoute
    ) -> NetworkRouteTransition? {
        if pending[owner] == nil, leases[owner]?.route == destination { return nil }
        if let active = pending[owner], active.destination == destination { return nil }
        let retiring = leases.removeValue(forKey: owner) ?? pending[owner]?.ticket.retiring
        let ticket = NetworkRouteTransition(owner: owner, id: UUID(), retiring: retiring)
        pending[owner] = Pending(ticket: ticket, destination: destination)
        return ticket
    }

    package mutating func commit(_ ticket: NetworkRouteTransition) -> NetworkRouteLease? {
        guard let active = pending[ticket.owner], active.ticket == ticket else { return nil }
        pending[ticket.owner] = nil
        let lease = NetworkRouteLease(owner: ticket.owner, id: UUID(), route: active.destination)
        leases[ticket.owner] = lease
        return lease
    }

    package mutating func remove(_ owner: BrowserNetworkOwner) -> NetworkRouteLease? {
        let retiring = leases.removeValue(forKey: owner) ?? pending[owner]?.ticket.retiring
        pending[owner] = nil
        return retiring
    }
}
