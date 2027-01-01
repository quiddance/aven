import AppKit
import AuthenticationServices
import AvenBridge
import AvenCore
import Combine

@MainActor
public final class SpaceVPN: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    public enum Status: Equatable {
        case off, connecting, authenticating, connected, disconnecting, directFallback, blocked(String)
        public var title: String {
            switch self {
            case .off: "VPN off"
            case .connecting: "Connecting"
            case .authenticating: "Sign in to VPN"
            case .connected: "VPN connected"
            case .disconnecting: "Disconnecting"
            case .directFallback: "VPN disconnected · Normal internet"
            case .blocked(let reason): reason
            }
        }
    }
    public struct Authentication: Identifiable {
        public let id = UUID()
        public let spaceID: UUID
        public let connectionName: String
        public let gateway: String
        public let message: String?
        public let error: String?
        public let fields: [Field]
        public struct Field: Identifiable {
            public var id: String { name }
            public let name: String
            public let label: String
            public let secret: Bool
            public let choices: [Choice]
            public let value: String
            public struct Choice: Identifiable {
                public var id: String { value }
                public let value: String
                public let label: String
            }
        }
        let requestID: UInt64
        let generation: UInt64
        let scope: VPNCredentialScope
        let usernameField: String?
        let passwordField: String?
        var suppliedValues: [String: String] = [:]
    }
    @Published public private(set) var connections: [VPNConnection] = []
    @Published public private(set) var authentication: Authentication?
    @Published public private(set) var error: String?
    @Published private var statuses: [UUID: Status] = [:]
    @Published public private(set) var configurationFailure: String?
    private weak var store: AvenStore?
    private let file: VPNConfigurationFile
    var credentials: any VPNCredentialStorage = KeychainVPNCredentials()
    var helperFactory: (VPNConnection, UUID, UInt64) async throws -> VPNHelperProcess = {
        connection, space, generation in
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/aven-vpn")
            .resolvingSymlinksInPath()
        guard executable.path.hasPrefix(Bundle.main.bundleURL.resolvingSymlinksInPath().path + "/"),
            FileManager.default.isExecutableFile(atPath: executable.path)
        else { throw VPNHelperFailure.unavailable }
        return try await VPNHelperProcess(
            executable: executable, space: space, generation: generation,
            configuration: connection.helperConfiguration)
    }

    private struct Runtime {
        let connection: VPNConnection
        let generation: UInt64
        var helper: VPNHelperProcess?
        var addresses: [String] = []
        var credentialAttempted = false
        var savedLoginUsed = false
        var remembered: (VPNCredentialScope, VPNLogin)?
    }
    private var runtime: [UUID: Runtime] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var manualStops = Set<UUID>()
    private var retiring = Set<UUID>()
    private var nextGeneration: UInt64 = 0
    private var currentBackground: [UUID: VPNTransportIdentity] = [:]
    private var snapshot: NSDictionary?
    private var sequence: UInt64 = 0
    private var pendingPageRoutes: [(Bool, String?) -> Void] = []
    private var shutdownRequested = false
    @Published private var suspended = false
    private var suspendedPlayback = Set<UUID>()
    private var pendingForms: [UUID: Authentication] = [:]
    private var observers: [NSObjectProtocol] = []
    private var webAuthentication: ASWebAuthenticationSession?
    private var webAuthenticationOwner: (UUID, UInt64)?

    init(store: AvenStore) {
        self.store = store
        file = VPNConfigurationFile(
            url: store.engine == nil || store.isPrivate
                ? nil : store.workspaceURL.deletingLastPathComponent().appendingPathComponent("vpn.json"))
        super.init()
        connections = file.configuration.connections
        configurationFailure = file.failure
        // Restoring saved settings must not start unattended authentication.
        manualStops = Set(file.configuration.spaces.keys)
        let center = NSWorkspace.shared.notificationCenter
        observers.append(
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.sleep() }
            })
        observers.append(
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.wake() }
            })
    }
    deinit {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for entry in runtime.values { entry.helper?.stop() }
    }
    public var available: Bool { (store?.engine?.spaceNetworkCapabilities ?? 0) == 511 }
    public func settings(for space: UUID) -> SpaceVPNSettings { file.configuration.spaces[space] ?? SpaceVPNSettings() }
    public func status(for space: UUID) -> Status {
        if let configurationFailure { return .blocked(configurationFailure) }
        guard settings(for: space).enabled else { return .off }
        guard available else { return .blocked("VPN is unavailable in this build") }
        if let value = statuses[space] { return value }
        guard let id = settings(for: space).connectionID, connections.contains(where: { $0.id == id }) else {
            return .blocked("Choose a VPN connection")
        }
        return settings(for: space).disconnectedTraffic == .allowDirect
            ? .directFallback : .blocked("VPN disconnected · Traffic blocked")
    }
    public func setSettings(_ settings: SpaceVPNSettings, for space: UUID) {
        guard let store, store.workspace.spaces.contains(where: { $0.id == space }) else { return }
        var next = file.configuration
        next.spaces[space] = settings
        do {
            try file.save(next)
            configurationFailure = nil
            error = nil
            manualStops.remove(space)
            reconcile()
        } catch { self.error = error.localizedDescription }
    }
    func prepareSpace(_ space: UUID, settings: SpaceVPNSettings) throws {
        guard settings.enabled else { return }
        guard configurationFailure == nil, available,
            connections.contains(where: { $0.id == settings.connectionID })
        else { throw VPNConfigurationError.invalid }
        var next = file.configuration
        next.spaces[space] = settings
        // Publish the policy before the workspace can expose this Space to Chromium.
        try file.save(next)
    }

    func discardPreparedSpace(_ space: UUID) {
        guard store?.workspace.spaces.contains(where: { $0.id == space }) == false,
            file.configuration.spaces[space] != nil
        else { return }
        var next = file.configuration
        next.spaces.removeValue(forKey: space)
        do { try file.save(next) } catch { self.error = error.localizedDescription }
    }

    public func saveConnection(_ value: VPNConnection) {
        var next = file.configuration
        do {
            try next.saveConnection(value)
            try file.save(next)
            connections = next.connections
            configurationFailure = nil
            error = nil
            reconcile()
        } catch { self.error = error.localizedDescription }
    }

    public func savedLogin(for connection: VPNConnection) async throws -> VPNLogin? {
        guard connection.rememberLogin != false, let saved = try await credentials.read(connection.id),
            saved.scope.gateway == connection.gateway, saved.scope.vpnProtocol == connection.service.rawValue
        else { return nil }
        return saved.login
    }

    public func saveConnection(_ value: VPNConnection, savedLogin: VPNLogin?) async -> Bool {
        guard value.isValid, savedLogin?.isValid != false else {
            error = VPNCredentialError.invalid.localizedDescription
            return false
        }
        do {
            let previous = try await credentials.read(value.id)
            if value.rememberLogin == false {
                try await credentials.remove(value.id)
            } else if let savedLogin {
                guard let previous, previous.scope.gateway == value.gateway,
                    previous.scope.vpnProtocol == value.service.rawValue
                else { throw VPNCredentialError.invalid }
                try await credentials.save(savedLogin, connectionID: value.id, scope: previous.scope)
            }
            for space in runtime.keys where runtime[space]?.connection.id == value.id {
                runtime[space]?.remembered = nil
            }
            saveConnection(value)
            guard error == nil else {
                if let previous {
                    try await credentials.save(previous.login, connectionID: value.id, scope: previous.scope)
                } else {
                    try await credentials.remove(value.id)
                }
                return false
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
    @discardableResult
    public func removeConnection(_ id: UUID) -> Bool {
        var next = file.configuration
        next.removeConnection(id)
        do {
            try file.save(next)
            connections = next.connections
            configurationFailure = nil
            error = nil
            reconcile()
            Task { do { try await credentials.remove(id) } catch { self.error = error.localizedDescription } }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    public func clearError() { error = nil }

    private var connectionVersions: [UUID: VPNConnectionVersion] {
        Dictionary(uniqueKeysWithValues: connections.map { ($0.id, $0.version) })
    }

    func webKitRestriction(profile: UUID, space: UUID? = nil) -> SpaceNetworkPolicy.DirectRouteRestriction? {
        guard configurationFailure == nil else { return .configuration }
        guard let store, !store.isPrivate, !shutdownRequested, !suspended, store.isProfileAccessible(profile)
        else { return .blocked(.inaccessibleProfile, nil) }
        let participants = store.workspace.backgroundNetworkSpaces(for: profile, isPrivate: false)
        let policies = store.workspace.spaces.filter { participants.contains($0.id) }.map { policy($0.id) }
        var changing = retiring
        let versions = connectionVersions
        for policy in policies where runtime[policy.spaceID] != nil {
            if case .tunnel = policy.route(connections: versions) { continue }
            changing.insert(policy.spaceID)
        }
        return SpaceNetworkPolicy.directRouteRestriction(
            space: space, policies: policies, connections: versions, changing: changing)
    }

    func reconcile() {
        guard !shutdownRequested, !suspended, let store else { return }
        store.invalidatePlaybackRoutes()
        for (id, value) in runtime {
            let settings = settings(for: id)
            if !settings.enabled || store.isSpaceLocked(id)
                || !connections.contains(where: {
                    $0.id == settings.connectionID && $0.version == value.connection.version
                })
            {
                disconnect(id, manual: false)
            }
        }
        apply()
        for space in store.workspace.spaces
        where settings(for: space.id).enabled && !store.isSpaceLocked(space.id)
            && runtime[space.id] == nil && !manualStops.contains(space.id) && !retiring.contains(space.id)
        {
            connect(space.id)
        }
    }
    public func connect(_ space: UUID) {
        guard available, !shutdownRequested, !suspended, let store, !store.isSpaceLocked(space),
            settings(for: space).enabled,
            !retiring.contains(space), runtime[space] == nil,
            let connection = connections.first(where: { $0.id == settings(for: space).connectionID })
        else { return }
        manualStops.remove(space)
        error = nil
        nextGeneration += 1
        let generation = nextGeneration
        runtime[space] = Runtime(connection: connection, generation: generation)
        statuses[space] = .connecting
        // A disconnected Space may have been using its permitted direct fallback.
        // Retire direct-only pages before starting authentication or the tunnel.
        store.invalidatePlaybackRoutes()
        apply()
        tasks[space] = Task { [weak self] in
            guard let self else { return }
            do {
                let helper = try await helperFactory(connection, space, generation)
                guard current(space, generation) else { helper.stop(); await helper.waitUntilStopped(); return }
                runtime[space]?.helper = helper
                for try await event in helper.events {
                    guard current(space, generation) else { break }
                    switch event.kind {
                    case .authenticate:
                        guard let form = event.form, let id = event.id else { throw VPNHelperFailure.invalidMessage }
                        try await authenticate(
                            form, id: id, space: space, generation: generation, connection: connection)
                    case .openAuthenticationBrowser:
                        guard let text = event.url, let url = URL(string: text), let id = event.id else {
                            throw VPNHelperFailure.invalidMessage
                        }
                        openAuthenticationBrowser(
                            url, request: id, space: space, generation: generation, helper: helper)
                    case .transportReady:
                        cancelWebAuthentication(space, generation)
                        runtime[space]?.addresses = event.addresses ?? []
                        if let (scope, login) = runtime[space]?.remembered {
                            runtime[space]?.remembered = nil
                            Task {
                                guard self.current(space, generation),
                                    self.connections.first(where: { $0.id == connection.id })?.rememberLogin == true
                                else { return }
                                do {
                                    try await self.credentials.save(login, connectionID: connection.id, scope: scope)
                                } catch { self.error = error.localizedDescription }
                            }
                        }
                        if authentication?.spaceID == space { authentication = nil }
                        apply()
                    case .stopped:
                        throw VPNHelperFailure.retired
                    }
                }
                if current(space, generation) { throw VPNHelperFailure.retired }
            } catch {
                if current(space, generation) {
                    if let credentialError = error as? VPNCredentialError {
                        self.error = credentialError.localizedDescription
                    } else if runtime[space]?.addresses.isEmpty == false {
                        self.error = "The VPN connection to \(connection.name) ended. Connect again to resume."
                    } else {
                        self.error =
                            "Could not connect to \(connection.name). Check its address and sign-in details, then try again."
                    }
                    disconnect(space, manual: true)
                }
            }
        }
    }
    public func disconnect(_ space: UUID) { disconnect(space, manual: true) }
    private func disconnect(_ space: UUID, manual: Bool) {
        if manual { manualStops.insert(space) }
        guard let entry = runtime.removeValue(forKey: space) else { apply(); return }
        retiring.insert(space)
        statuses[space] = .disconnecting
        tasks.removeValue(forKey: space)?.cancel()
        pendingForms[space] = nil
        if authentication?.spaceID == space { authentication = nil; showNextAuthentication() }
        cancelWebAuthentication(space, entry.generation)
        // Publish a blocked route before allowing configured direct fallback.
        apply()
        entry.helper?.stop()
        Task {
            await entry.helper?.waitUntilStopped()
            retiring.remove(space)
            statuses[space] = nil
            reconcile()
        }
    }
    private func current(_ space: UUID, _ generation: UInt64) -> Bool {
        runtime[space]?.generation == generation && !shutdownRequested
    }
    private func policy(_ space: UUID) -> SpaceNetworkPolicy {
        let settings = settings(for: space)
        let entry = runtime[space]
        let transport = entry.flatMap { value in
            value.addresses.isEmpty
                ? nil
                : VPNTransportIdentity(
                    spaceID: space, connection: value.connection.version, generation: value.generation)
        }
        return SpaceNetworkPolicy(spaceID: space, settings: settings, transport: transport)
    }
    private func specification(_ route: BrowserNetworkRoute, space: UUID? = nil) -> [String: Any] {
        var row: [String: Any] = space.map { ["space": $0.uuidString] } ?? [:]
        switch route {
        case .direct: row["mode"] = "direct"
        case .blocked: row["mode"] = "blocked"
        case .tunnel(let transport):
            row.merge([
                "mode": "vpn", "carrier": transport.spaceID.uuidString, "generation": transport.generation,
                "addresses": runtime[transport.spaceID]?.addresses ?? [],
            ]) { _, value in value }
        }
        return row
    }
    func preparePageRoutes(_ completion: @escaping (Bool, String?) -> Void) {
        pendingPageRoutes.append(completion)
        apply()
    }
    private func apply() {
        guard let store, let engine = store.engine,
            engine.responds(to: #selector(AVEngine.configureNetworks(_:completion:)))
        else {
            let waiting = pendingPageRoutes
            pendingPageRoutes.removeAll()
            for completion in waiting { completion(false, "The browser network routes are unavailable.") }
            return
        }
        let versions = connectionVersions
        var profiles: [String: [[String: Any]]] = [:]
        for profile in store.workspace.profiles {
            let accessible = store.isProfileAccessible(profile.id) && configurationFailure == nil && !shutdownRequested
            let spaces = store.workspace.backgroundNetworkSpaces(for: profile.id, isPrivate: store.isPrivate)
            let policies = spaces.sorted { $0.uuidString < $1.uuidString }.map(policy)
            var rows: [[String: Any]] = []
            for space in store.workspace.spaces {
                let route: BrowserNetworkRoute =
                    !accessible || store.isSpaceLocked(space.id) || retiring.contains(space.id)
                    ? .blocked(.inaccessibleProfile) : policy(space.id).route(connections: versions)
                rows.append(specification(route, space: space.id))
            }
            let background = SpaceNetworkPolicy.backgroundRoute(
                policies: policies, connections: versions,
                accessible: accessible && retiring.isDisjoint(with: spaces), current: currentBackground[profile.id])
            if case .tunnel(let carrier) = background {
                currentBackground[profile.id] = carrier
            } else {
                currentBackground[profile.id] = nil
            }
            rows.append(specification(background))
            profiles[profile.id.uuidString] = rows
        }
        let next: NSDictionary = ["profiles": profiles]
        // A newly registered page owner needs an engine acknowledgment even when policy is unchanged.
        guard !pendingPageRoutes.isEmpty || snapshot?.isEqual(next) != true else { return }
        snapshot = next
        sequence += 1
        let revision = sequence
        engine.configureNetworks?(["profiles": profiles]) { [weak self] applied, failure in
            MainActor.assumeIsolated {
                guard let self, self.sequence == revision else { return }
                let waiting = self.pendingPageRoutes
                self.pendingPageRoutes.removeAll()
                if !applied {
                    self.snapshot = nil
                    for id in Array(self.runtime.keys) { self.disconnect(id, manual: true) }
                    self.error = "VPN routes could not be applied. Traffic remains blocked; reconnect to try again."
                } else {
                    for (id, entry) in self.runtime where !entry.addresses.isEmpty { self.statuses[id] = .connected }
                }
                let ready = applied && !self.shutdownRequested
                for completion in waiting {
                    completion(ready, ready ? nil : failure ?? "The browser network routes could not be prepared.")
                }
            }
        }
    }
    func openFlow(space: UUID, generation: UInt64, operation: String, endpoint: String) async -> FileHandle? {
        guard current(space, generation), let helper = runtime[space]?.helper, !retiring.contains(space) else {
            return nil
        }
        let file = try? await helper.openFlow(operation: operation, endpoint: endpoint)
        guard current(space, generation) else { try? file?.close(); return nil }
        return file
    }
    func resolve(space: UUID, generation: UInt64, host: String, includingAliases: Bool) async -> ([String], [String]) {
        guard current(space, generation), let helper = runtime[space]?.helper,
            let result = try? await helper.resolve(host, includingAliases: includingAliases),
            current(space, generation)
        else { return ([], []) }
        return result
    }
    func defersPlayback(_ id: UUID) -> Bool { suspended && suspendedPlayback.contains(id) }

    private func sleep() async {
        suspended = true
        if let store, !store.isPrivate {
            // Stopping observers can synchronously complete an in-flight return to Chromium.
            // Defer every affected tab and detach its page before invoking those callbacks.
            let ids = store.pages.compactMap { $0.value is StreamingPage ? $0.key : nil }
            suspendedPlayback.formUnion(ids)
            for id in ids { store.pages[id] = nil }
            store.localProfiles.stopSessions { _, _ in true }
        }
        for id in Array(runtime.keys) { disconnect(id, manual: false) }
    }
    private func wake() {
        let resuming = suspended
        suspended = false
        reconcile()
        let previous = suspendedPlayback
        suspendedPlayback.removeAll()
        guard !shutdownRequested, let store, !store.isShutDown else { return }
        if resuming { store.resumeCookieSessions() }
        for id in previous where store.pageShouldBeVisible(id) {
            if let tab = store.tab(id) { store.ensurePage(tab) }
        }
    }
    func shutdown() {
        shutdownRequested = true
        let waiting = pendingPageRoutes
        pendingPageRoutes.removeAll()
        for completion in waiting { completion(false, "The browser is closing.") }
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        for entry in runtime.values { entry.helper?.stop() }
        runtime.removeAll()
        webAuthentication?.cancel(); webAuthentication = nil
        authentication = nil
        snapshot = nil
        apply()
    }
    public func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor()
    }
}

extension SpaceVPN {
    private func authenticate(
        _ form: VPNAuthenticationForm, id: UInt64, space: UUID, generation: UInt64, connection: VPNConnection
    ) async throws {
        if runtime[space]?.savedLoginUsed == true, form.loginFields(afterCredentialAttempt: false) != nil {
            throw VPNCredentialError.rejected
        }
        let login = form.loginFields(afterCredentialAttempt: runtime[space]?.credentialAttempted ?? true)
        let username = login?.username, password = login?.password
        if form.error != nil { runtime[space]?.remembered = nil }
        let groups = Dictionary(
            uniqueKeysWithValues: form.fields.filter { $0.choices != nil }.map { ($0.name, $0.value ?? "") })
        let encoded = (try? JSONSerialization.data(withJSONObject: groups, options: [.sortedKeys])) ?? Data()
        let scope = VPNCredentialScope(
            gateway: form.gateway, vpnProtocol: connection.service.rawValue,
            realm: String(data: encoded, encoding: .utf8) ?? "")
        var saved: VPNLogin?
        if form.error == nil, username != nil, password != nil, scope.isValid, connection.rememberLogin != false {
            let record = try await credentials.read(connection.id)
            if record?.scope == scope { saved = record?.login }
        }
        guard current(space, generation) else { return }
        var supplied: [String: String] = [:]
        if let saved, let username, let password {
            supplied[username] = saved.username
            supplied[password] = saved.password
            for field in form.fields where field.choices?.contains(where: { $0.value == field.value }) == true {
                supplied[field.name] = field.value
            }
            runtime[space]?.credentialAttempted = true
            runtime[space]?.savedLoginUsed = true
            if form.fields.allSatisfy({ supplied[$0.name] != nil }) {
                try await runtime[space]?.helper?.answer(id: id, accepted: true, values: supplied)
                if current(space, generation) { statuses[space] = .connecting }
                return
            }
        }
        let fields = form.fields.filter { supplied[$0.name] == nil }.map { field in
            Authentication.Field(
                name: field.name, label: field.label.isEmpty ? field.name : field.label, secret: field.secret,
                choices: (field.choices ?? []).map { .init(value: $0.value, label: $0.label) },
                value: field.secret ? "" : field.value ?? "")
        }
        let challenge = Authentication(
            spaceID: space, connectionName: connection.name, gateway: form.gateway,
            message: form.message, error: form.error, fields: fields, requestID: id, generation: generation,
            scope: scope, usernameField: saved == nil ? username : nil, passwordField: saved == nil ? password : nil,
            suppliedValues: supplied)
        pendingForms[space] = challenge
        if authentication == nil { authentication = challenge }
        statuses[space] = .authenticating
    }
    public func authentication(for space: UUID) -> Authentication? { pendingForms[space] }
    public func answerAuthentication(_ id: UUID, values: [String: String]) {
        guard let form = pendingForms.values.first(where: { $0.id == id }), current(form.spaceID, form.generation),
            let entry = runtime[form.spaceID], let helper = entry.helper
        else { return }
        authentication = nil
        pendingForms[form.spaceID] = nil
        showNextAuthentication()
        Task {
            do {
                let values = values.merging(form.suppliedValues) { _, saved in saved }
                let choicesUnchanged = form.fields.filter { !$0.choices.isEmpty }.allSatisfy {
                    values[$0.name] == $0.value
                }
                if choicesUnchanged, let user = form.usernameField, let password = form.passwordField {
                    runtime[form.spaceID]?.credentialAttempted = true
                    if connections.first(where: { $0.id == entry.connection.id })?.rememberLogin == true,
                        let username = values[user], let secret = values[password]
                    {
                        let login = VPNLogin(username: username, password: secret)
                        if login.isValid { runtime[form.spaceID]?.remembered = (form.scope, login) }
                    }
                }
                guard current(form.spaceID, form.generation) else { return }
                try await helper.answer(id: form.requestID, accepted: true, values: values)
                if current(form.spaceID, form.generation) { statuses[form.spaceID] = .connecting }
            } catch {
                self.error = error.localizedDescription
                disconnect(form.spaceID)
            }
        }
    }
    public func cancelAuthentication(_ id: UUID) {
        guard let form = pendingForms.values.first(where: { $0.id == id }) else { return }
        disconnect(form.spaceID)
    }
    private func showNextAuthentication() {
        authentication = pendingForms.values.sorted { $0.spaceID.uuidString < $1.spaceID.uuidString }.first
    }
    private func openAuthenticationBrowser(
        _ url: URL, request: UInt64, space: UUID, generation: UInt64, helper: VPNHelperProcess
    ) {
        guard webAuthentication == nil else { disconnect(space); return }
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.webAuthenticationOwner?.0 == space, self.webAuthenticationOwner?.1 == generation
                else { return }
                self.webAuthenticationOwner = nil
                self.webAuthentication = nil
                if self.current(space, generation) { self.disconnect(space) }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = true
        webAuthenticationOwner = (space, generation)
        webAuthentication = session
        statuses[space] = .authenticating
        let started = session.start()
        Task {
            do { try await helper.answer(id: request, accepted: started) } catch {
                if current(space, generation) { disconnect(space) }
            }
        }
        if !started { disconnect(space) }
    }
    private func cancelWebAuthentication(_ space: UUID, _ generation: UInt64) {
        guard webAuthenticationOwner?.0 == space, webAuthenticationOwner?.1 == generation else { return }
        webAuthenticationOwner = nil
        webAuthentication?.cancel()
        webAuthentication = nil
    }
}
