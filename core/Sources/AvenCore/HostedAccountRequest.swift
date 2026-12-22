import Foundation

/// Fixed by trusted build inputs, independent of the provider's response.
public struct HostedAccountOrigins: Sendable {
    private let checkout: String
    private let portal: String

    public init(checkout: String, portal: String) {
        self.checkout = checkout
        self.portal = portal
    }

    public subscript(page: HostedAccountPage) -> String {
        page == .portal ? portal : checkout
    }
}

/// Requests carry no URL or provider credentials. Only the host can resolve one.
public enum HostedAccountPage: Equatable, Sendable {
    case checkout, checkoutFor(BillingInterval), portal

    public static func accepts(_ url: URL, host: String) -> Bool {
        guard url.baseURL == nil, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.scheme == "https", parts.user == nil, parts.password == nil, parts.port == nil,
            !host.isEmpty, parts.percentEncodedHost == host,
            parts.path.count > 1
        else { return false }
        return true
    }

    func permits(_ status: ModuleAccount.Status?) -> Bool {
        switch self {
        case .checkout, .checkoutFor: status == .needsSubscription
        case .portal: status == .connected || status == .needsSubscription || status == .entitled
        }
    }
}

/// Bind a user action to the verified device and membership displayed when it was requested.
public struct HostedAccountRequest: Sendable {
    public let page: HostedAccountPage
    private let checkpoint: ManagedCheckpoint
    private let device: ManagedDevice

    private let host: String

    public init?(
        _ page: HostedAccountPage, origins: HostedAccountOrigins, provider: any ManagedProvider,
        snapshot: ManagedSnapshot?
    ) {
        host = origins[page]
        let account = ModuleAccount(
            provider: provider.availability, snapshot: snapshot,
            billingAvailable: provider.supportsHostedBilling)
        guard account.canManageBilling, page.permits(account.status),
            case .connected(let member) = snapshot, let checkpoint = member.checkpoint
        else { return nil }
        self.page = page
        self.checkpoint = checkpoint
        device = member.current
    }

    public var operation: ManagedOperation {
        switch page {
        case .checkout: .checkout
        case .checkoutFor(let interval): .checkoutFor(interval)
        case .portal: .portal
        }
    }

    package func matches(_ member: ManagedMembership) -> Bool {
        member.current == device && member.checkpoint?.identity == checkpoint.identity
            && member.checkpoint?.head == checkpoint.head
    }

    public func destination(for response: ManagedSnapshot) throws -> URL {
        guard case .connected(let member) = response, matches(member),
            let url = member.hostedPage, HostedAccountPage.accepts(url, host: host)
        else { throw ManagedError.invalid }
        return url
    }
}
