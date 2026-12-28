import AvenCore
import Foundation

typealias IntegrationData = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String { self[key] as? String ?? "" }
    func id(_ key: String) -> UUID? { UUID(uuidString: string(key)) }
    func flag(_ key: String) -> Bool { self[key] as? Bool ?? false }
    func number(_ key: String) -> Int { self[key] as? Int ?? 0 }
}

// Only an explicit empty string means no connection. A malformed ID must
// never clear an assignment or turn an edit into a new connection.
private func vpnID(_ value: Any?) throws -> UUID? {
    guard let text = value as? String else { throw WorkspaceStatus.invalid }
    if text.isEmpty { return nil }
    guard let id = UUID(uuidString: text) else { throw WorkspaceStatus.invalid }
    return id
}

private struct VPNAssignment: Decodable {
    let expectedId: String
    let expectedDirect: Bool
    let id: String
    let revision: String
    let direct: Bool

    func apply(to configuration: inout VPNConfiguration, space: UUID) throws {
        // Another window can refresh the shared settings snapshot while this
        // dialog is open. Compare its own initial values with the saved route.
        let current = configuration.spaces[space] ?? .init()
        guard !current.enabled, current.connectionID == (try vpnID(expectedId)),
            current.disconnectedTraffic == (expectedDirect ? .allowDirect : .block)
        else { throw WorkspaceStatus.invalid }

        let selected = try vpnID(id)
        if let selected {
            guard let version = UUID(uuidString: revision),
                configuration.connections.contains(where: { $0.id == selected && $0.revision == version })
            else { throw WorkspaceStatus.invalid }
        } else if !revision.isEmpty {
            throw WorkspaceStatus.invalid
        }
        configuration.spaces[space] = .init(
            enabled: false, connectionID: selected, disconnectedTraffic: direct ? .allowDirect : .block)
    }
}

@c(aven_core_workspace_integrations)
public func desktopIntegrationQuery(
    _ handle: UnsafeMutableRawPointer?, _ request: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let request, let raw = String(validatingCString: request), raw.utf8.count <= 4_194_304,
        let input = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? IntegrationData
    else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let response: IntegrationData
    do {
        response = try owner.integrations.perform(input, owner: owner)
    } catch {
        let message: String
        if error is VPNConfigurationError {
            message = "Check the connection name and HTTPS gateway. The settings could not be saved."
        } else if let live = error as? LiveFolderAPIError {
            message = live.localizedDescription
        } else {
            message = "Couldn’t apply this change. Check the current Space, account and settings."
        }
        response = ["error": message]
    }
    // A preview poll must not replace focused controls just because dictionary
    // iteration changed the order of otherwise identical response fields.
    let options: JSONSerialization.WritingOptions = input.string("op") == "preview" ? .sortedKeys : []
    guard let data = try? JSONSerialization.data(withJSONObject: response, options: options) else { return nil }
    return copyString(String(decoding: data, as: UTF8.self))
}

final class DesktopIntegrations {
    let reads: DesktopIntegrationReads
    private var vpn: VPNConfiguration?

    init(fetch: LiveFolderAPI.Fetch? = nil) {
        reads = DesktopIntegrationReads(fetch: fetch)
    }

    func perform(_ input: IntegrationData, owner: DesktopWorkspace) throws -> IntegrationData {
        let op = input.string("op")
        if op == "available" { return ["ok": true] }
        guard let workspace = owner.snapshot else { throw WorkspaceStatus.invalid }
        let spaces = workspace.spaces.filter {
            owner.spaceIsAccessible($0.id) && owner.profileIsAccessible($0.profileID)
        }
        if op == "result" || op == "poll" {
            return try reads.tick(input, owner: owner, spaces: spaces)
        }
        if ["preview", "options", "open", "retry", "badge"].contains(op) {
            return try reads.preview(input, spaces: spaces)
        }
        guard let space = spaces.first(where: { $0.id == (input.id("space") ?? workspace.selectedSpaceID) }),
            let profile = workspace.profiles.first(where: { $0.id == space.profileID })
        else { throw WorkspaceStatus.invalid }
        if op == "settings" {
            var output: IntegrationData = [
                "space": space.id.uuidString, "profile": profile.id.uuidString, "name": profile.name,
            ]
            switch input.string("section") {
            case "vpn":
                // Privacy may send just a Space or an empty initial selection.
                // A Space menu supplies both identifiers and cannot fall back.
                let requested = try vpnID(input["space"] ?? "")
                if input["profile"] != nil {
                    guard requested == space.id, input.id("profile") == profile.id else {
                        throw WorkspaceStatus.invalid
                    }
                }
                do {
                    var configuration = VPNConfiguration()
                    if FileManager.default.fileExists(atPath: owner.file.vpnURL.path) {
                        configuration = try VPNConfiguration.read(from: owner.file.vpnURL)
                    }
                    vpn = configuration
                    let route = configuration.spaces[space.id] ?? .init()
                    output["selected"] = route.connectionID?.uuidString ?? ""
                    output["direct"] = route.disconnectedTraffic == .allowDirect
                    output["protocols"] = VPNConnection.Service.allCases.map { ["id": $0.rawValue, "name": $0.title] }
                    output["connections"] = configuration.connections.map { c -> IntegrationData in
                        [
                            "id": c.id.uuidString, "revision": c.revision.uuidString, "name": c.name, "url": c.gateway,
                            "service": c.service.rawValue, "disableUDP": c.disableUDP, "keepAlive": c.keepAlive == true,
                        ]
                    }
                } catch {
                    vpn = nil
                    return ["error": "Couldn’t read saved VPN connections. No changes were made."]
                }
            case "live":
                let prefs = profile.preferences ?? .init()
                let live = prefs.liveFolders ?? .init()
                output["automatic"] = live.automaticRefresh
                output["minutes"] = live.refreshMinutes
                output["discover"] = live.automaticConnections != false
                output["defaultPeriod"] = LiveFolderActivityPeriod.defaultPeriod.rawValue
                output["periods"] = LiveFolderActivityPeriod.allCases.map { ["id": $0.rawValue, "name": $0.title] }
                output["services"] = LiveFolderService.allCases.map { ["id": $0.rawValue, "name": $0.rawValue] }
                let sources = prefs.liveFolderSources.filter { $0.profileID == profile.id }
                let groups = Dictionary(grouping: sources, by: \.service)
                var positions: [LiveFolderService: Int] = [:]
                output["connections"] = sources.compactMap { source -> IntegrationData? in
                    let service = source.service
                    positions[service, default: 0] += 1
                    let number = positions[service, default: 0]
                    // A Space can attach one folder per service. Number before filtering so
                    // the attached connection keeps the same label in every eligible Space.
                    let folder = space.folders.first { $0.live?.service == service }
                    guard folder == nil || folder?.live?.connectionID == source.connectionID else { return nil }
                    let multiple = (groups[service]?.count ?? 0) > 1
                    return [
                        "label": multiple ? "\(service.rawValue) \(number)" : service.rawValue,
                        "id": source.connectionID.uuidString, "revision": source.revision.uuidString,
                        "service": source.service.rawValue, "attached": folder != nil,
                        "dismissed": folder?.live?.dismissedItems.count ?? 0, "paused": source.paused,
                        "session": source.sessionURL != nil,
                        "url": source.sessionURL?.absoluteString ?? source.site?.absoluteString ?? "",
                        "feeds": source.feeds.map(\.absoluteString).joined(separator: "\n"),
                        "assigned": source.includeAssigned, "authored": source.includeAuthored,
                        "mentions": source.includeMentions, "reviews": source.includeReviews,
                        "issues": source.includeIssues, "pulls": source.includePullRequests,
                        "period": source.effectiveActivityPeriod.rawValue,
                        "status": reads.status[source.connectionID] ?? "",
                    ]
                }
            case "essential":
                let prefs = space.dynamicEssentials ?? .init()
                output["enabled"] = prefs.enabled
                output["automatic"] = prefs.automaticRefresh
                output["minutes"] = prefs.refreshMinutes
                output["badges"] = prefs.badges
                output["services"] = EssentialService.allCases.map { service -> IntegrationData in
                    [
                        "id": service.rawValue, "name": service.name,
                        "enabled": !prefs.disabledServices.contains(service),
                        "filters": service.filters.map { ["id": $0.rawValue, "name": $0.name] },
                    ]
                }
                output["tabs"] = space.tabs.filter(\.isEssential).map(Self.options)
            default: throw WorkspaceStatus.invalid
            }
            output["spaces"] = spaces.map { s -> IntegrationData in
                var row: IntegrationData = [
                    "id": s.id.uuidString, "name": s.name, "profile": s.profileID.uuidString,
                    "subtitle": workspace.profiles.first(where: { $0.id == s.profileID })?.name ?? "",
                ]
                if input.string("section") == "vpn" {
                    let route = vpn?.spaces[s.id] ?? .init()
                    row["selected"] = route.connectionID?.uuidString ?? ""
                    row["direct"] = route.disconnectedTraffic == .allowDirect
                }
                return row
            }
            return output
        }
        guard input.id("space") == space.id, input.id("profile") == profile.id else { throw WorkspaceStatus.invalid }
        switch op {
        case "vpnValidate":
            return ["valid": try vpnDraft(input).isValid]
        case "vpnSave", "vpnRemove", "assign":
            try saveVPN(input, space: space, file: owner.file.vpnURL)
        case "liveSettings":
            var live = profile.preferences?.liveFolders ?? .init()
            live.automaticRefresh = input.flag("automatic")
            live.automaticConnections = input.flag("discover")
            live.refreshMinutes = input.number("minutes")
            guard live.isValid, try owner.mutate({ $0.updateProfilePreferences(profile.id) { $0.liveFolders = live } })
            else { throw WorkspaceStatus.invalid }
            reads.prune(owner)
        case "essentialSettings", "service":
            var prefs = space.dynamicEssentials ?? .init()
            if op == "service" {
                guard let service = EssentialService(rawValue: input.string("service")) else {
                    throw WorkspaceStatus.invalid
                }
                if input.flag("enabled") {
                    prefs.disabledServices.remove(service)
                } else {
                    prefs.disabledServices.insert(service)
                }
            } else {
                prefs.enabled = input.flag("enabled")
                prefs.automaticRefresh = input.flag("automatic")
                prefs.badges = input.flag("badges")
                prefs.refreshMinutes = input.number("minutes")
            }
            guard try owner.mutate({ $0.updateDynamicEssentialPreferences(inSpace: space.id) { $0 = prefs } })
            else { throw WorkspaceStatus.invalid }
            reads.prune(owner)
        case "customize":
            try customize(input, space: space, owner: owner)
        default:
            try liveAction(input, space: space, profile: profile, owner: owner)
        }
        return ["changed": true]
    }

    static func options(_ tab: AvenTab) -> IntegrationData {
        let source = EssentialSource(tab: tab)
        let settings = source?.settings ?? tab.essentialPreview ?? .init()
        return [
            "id": tab.id.uuidString, "name": tab.customTitle ?? tab.pinnedTitle ?? tab.title,
            "enabled": settings.enabled, "service": settings.service?.rawValue ?? "",
            "detected": source?.service.rawValue ?? "", "url": settings.source?.absoluteString ?? "",
            "filter": settings.filter.rawValue, "limit": settings.limit,
        ]
    }

    private func customize(_ input: IntegrationData, space: AvenSpace, owner: DesktopWorkspace) throws {
        guard let index = space.tabs.firstIndex(where: { $0.id == input.id("id") && $0.isEssential }),
            let filter = EssentialFilter(rawValue: input.string("filter"))
        else { throw WorkspaceStatus.invalid }
        var tab = space.tabs[index]
        var settings = EssentialPreviewSettings()
        settings.service = EssentialService(rawValue: input.string("service"))
        settings.enabled = input.flag("enabled")
        settings.filter = filter
        settings.limit = input.number("limit")
        let address = input.string("url")
        if !address.isEmpty {
            guard let url = URL(string: address), EssentialService.safe(url) else { throw WorkspaceStatus.invalid }
            settings.source = url
        }
        tab.essentialPreview = settings
        guard settings.isValid, let source = EssentialSource(tab: tab), source.service.filters.contains(filter),
            EssentialService.safe(source.requestURL)
        else { throw WorkspaceStatus.invalid }
        try owner.mutate { workspace in
            guard let si = workspace.spaceIndex(space.id), workspace.spaces[si].tabs[index].id == tab.id
            else { throw WorkspaceStatus.invalid }
            workspace.spaces[si].tabs[index].essentialPreview = settings
        }
        reads.invalidate(tab.id)
    }

    private func vpnDraft(_ input: IntegrationData, existing: VPNConnection = VPNConnection()) throws -> VPNConnection {
        guard let service = VPNConnection.Service(rawValue: input.string("service")) else {
            throw WorkspaceStatus.invalid
        }
        var value = existing
        value.name = input.string("name").trimmingCharacters(in: .whitespacesAndNewlines)
        value.gateway = input.string("url").trimmingCharacters(in: .whitespacesAndNewlines)
        value.service = service
        value.disableUDP = input.flag("disableUDP")
        value.keepAlive = input.flag("keepAlive")
        return value
    }

    private func saveVPN(_ input: IntegrationData, space: AvenSpace, file: URL) throws {
        guard let snapshot = vpn else { throw WorkspaceStatus.invalid }
        var next = FileManager.default.fileExists(atPath: file.path) ? try VPNConfiguration.read(from: file) : .init()
        if input.string("op") == "assign" {
            let data = try JSONSerialization.data(withJSONObject: input)
            let assignment = try JSONDecoder().decode(VPNAssignment.self, from: data)
            try assignment.apply(to: &next, space: space.id)
        } else {
            guard next == snapshot else { throw WorkspaceStatus.invalid }
            let id = try vpnID(input["id"] ?? "")
            let existing = next.connections.first { $0.id == id }
            guard id == nil || (existing != nil && existing?.revision == input.id("revision")) else {
                throw WorkspaceStatus.invalid
            }
            if input.string("op") == "vpnRemove" {
                guard let id else { throw WorkspaceStatus.invalid }
                next.removeConnection(id)
                for (key, route) in next.spaces where !route.enabled && route.connectionID == id {
                    next.spaces[key]?.connectionID = nil
                }
            } else {
                try next.saveConnection(vpnDraft(input, existing: existing ?? VPNConnection()))
            }
        }
        try next.write(to: file)
        vpn = next
    }
}
