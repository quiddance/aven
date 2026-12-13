import Foundation

/// A projection for presentation only. A linked module is never proof of entitlement.
public struct ModuleAccount: Equatable, Sendable {
    public enum Status: UInt8, Sendable {
        case unverified = 1, connected, needsSubscription, entitled, closed
    }

    public let status: Status?
    public let canManageBilling: Bool

    public init(provider: ManagedServiceStatus, snapshot: ManagedSnapshot?) {
        guard provider != .excluded, provider != .disabled, provider != .unavailable else {
            status = nil
            canManageBilling = false
            return
        }
        guard case .connected(let member) = snapshot, member.checkpoint != nil, member.hostedPage == nil else {
            if case .closed = snapshot { status = .closed } else { status = .unverified }
            canManageBilling = false
            return
        }
        canManageBilling = member.current.canManageBilling
        switch member.status {
        case .needsSubscription: status = .needsSubscription
        case .entitled: status = .entitled
        default: status = .connected
        }
    }

    public static let excluded = Self(provider: .excluded, snapshot: nil)
}

/// Grants are local to one module. Dependencies never grant capabilities to their consumers.
public struct ModuleCapabilities: OptionSet, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let openShortcuts = Self(rawValue: 1)
    public static let accountStatus = Self(rawValue: 2)
    public static let billing = Self(rawValue: 4)
}

public struct ModuleRegistration: Sendable, Identifiable {
    public let id: String
    public let requires: [String]
    public let capabilities: ModuleCapabilities

    public init(id: String, requires: [String] = [], capabilities: ModuleCapabilities = []) {
        self.id = id
        self.requires = requires
        self.capabilities = capabilities
    }
}

public enum ModuleIntent: Equatable, Sendable {
    case openShortcuts
}

public struct ModuleLifetime {
    fileprivate let accountChanged: (ModuleAccount.Status) -> Void
    fileprivate let shutdown: () -> Void

    public init(accountChanged: @escaping (ModuleAccount.Status) -> Void = { _ in }, shutdown: @escaping () -> Void) {
        self.accountChanged = accountChanged
        self.shutdown = shutdown
    }
}

/// One activation per module in a host. A stopped activation can never become valid again.
@MainActor
public final class ActiveModule: Identifiable {
    public nonisolated let id: String
    public let capabilities: ModuleCapabilities
    private var lifetime: ModuleLifetime?
    private var lastStatus: ModuleAccount.Status?
    private var surfaces: [UUID: () -> Void] = [:]

    fileprivate init(_ registration: ModuleRegistration, lifetime: ModuleLifetime) {
        id = registration.id
        capabilities = registration.capabilities
        self.lifetime = lifetime
    }

    fileprivate func update(_ account: ModuleAccount) {
        guard capabilities.contains(.accountStatus), let status = account.status, status != lastStatus else { return }
        lastStatus = status
        lifetime?.accountChanged(status)
    }

    public func snapshot(dark: Bool, account: ModuleAccount) -> Data? {
        guard lifetime != nil, !capabilities.contains(.billing) || account.canManageBilling else { return nil }
        let appearance: UInt8 = dark ? 1 : 0
        guard capabilities.contains(.accountStatus) else { return Data([1, appearance]) }
        guard let status = account.status else { return nil }
        return Data([2, appearance, status.rawValue])
    }

    public func intent(_ data: Data) -> ModuleIntent? {
        guard lifetime != nil, capabilities.contains(.openShortcuts), data == Data([1, 1]) else { return nil }
        return .openShortcuts
    }

    public func attach(close: @escaping () -> Void) -> UUID? {
        guard lifetime != nil else { return nil }
        let token = UUID()
        surfaces[token] = close
        return token
    }

    public func detach(_ token: UUID) { surfaces[token] = nil }

    fileprivate func stop() {
        let finish = lifetime?.shutdown
        lifetime = nil
        let callbacks = surfaces.values
        surfaces.removeAll()
        for close in callbacks { close() }
        finish?()
    }
}

/// Resolve in stable dependency order. No factories run during registration.
@MainActor
public final class ModuleRegistry {
    public enum Block: Equatable {
        case invalidRegistration, missingCapability, dependency(String), cycle, startFailed
    }

    public typealias Start = (String) -> ModuleLifetime?
    public private(set) var active: [ActiveModule] = []
    public private(set) var blocked: [String: Block] = [:]
    private let ordered: [ModuleRegistration]
    private let invalid: [String: Block]
    private let start: Start

    public init(_ registrations: [ModuleRegistration], start: @escaping Start) {
        self.start = start
        var issues: [String: Block] = [:]
        let ids = Dictionary(grouping: registrations, by: \.id)
        for item in registrations {
            if ids[item.id]?.count != 1 || !Self.valid(item.id) || Set(item.requires).count != item.requires.count {
                issues[item.id] = .invalidRegistration
            } else if let missing = item.requires.first(where: { ids[$0] == nil }) {
                issues[item.id] = .dependency(missing)
            }
        }
        var pending = registrations.filter { issues[$0.id] == nil }
        var result: [ModuleRegistration] = []
        var resolved = Set(issues.keys)
        while let index = pending.firstIndex(where: { $0.requires.allSatisfy(resolved.contains) }) {
            let item = pending.remove(at: index)
            if let failed = item.requires.first(where: { issues[$0] != nil }) {
                issues[item.id] = .dependency(failed)
            } else {
                result.append(item)
            }
            resolved.insert(item.id)
        }
        for item in pending { issues[item.id] = .cycle }
        ordered = result
        invalid = issues
    }

    deinit {
        // SwiftUI can discard a hidden host without delivering onDisappear.
        let remaining = active
        if !remaining.isEmpty {
            Task { @MainActor in
                for module in remaining.reversed() { module.stop() }
            }
        }
    }

    private static func valid(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 46 || $0 == 45 }
    }

    /// Hosts supply their supported actions. Account grants come only from the current projection.
    public func update(account: ModuleAccount, supportsShortcuts: Bool) {
        var available: ModuleCapabilities = supportsShortcuts ? [.openShortcuts] : []
        if account.status != nil { available.insert(.accountStatus) }
        if account.canManageBilling { available.insert(.billing) }
        blocked = invalid
        var eligible = Set<String>()
        for item in ordered {
            if !available.isSuperset(of: item.capabilities) {
                blocked[item.id] = .missingCapability
            } else if let missing = item.requires.first(where: { !eligible.contains($0) }) {
                blocked[item.id] = .dependency(missing)
            } else {
                eligible.insert(item.id)
            }
        }
        for module in active.reversed() where !eligible.contains(module.id) { module.stop() }
        let existing = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        var running = Set<String>()
        active = ordered.compactMap { item in
            guard eligible.contains(item.id) else { return nil }
            if let missing = item.requires.first(where: { !running.contains($0) }) {
                blocked[item.id] = .dependency(missing)
                return nil
            }
            let module: ActiveModule
            if let current = existing[item.id] {
                module = current
            } else if let lifetime = start(item.id) {
                module = ActiveModule(item, lifetime: lifetime)
            } else {
                blocked[item.id] = .startFailed
                return nil
            }
            module.update(account)
            running.insert(item.id)
            return module
        }
    }

    public func close() {
        for module in active.reversed() { module.stop() }
        active = []
        blocked = [:]
    }
}
