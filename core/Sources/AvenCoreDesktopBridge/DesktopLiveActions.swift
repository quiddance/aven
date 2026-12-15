import AvenCore
import Foundation

extension DesktopIntegrations {
    func liveAction(_ input: IntegrationData, space: AvenSpace, profile: AvenProfile, owner: DesktopWorkspace) throws {
        let op = input.string("op")
        let existing = profile.preferences?.liveFolderSources.first { $0.connectionID == input.id("id") }
        guard let service = LiveFolderService(rawValue: input.string("service")),
            existing?.revision == input.id("revision"), existing?.connectionID == input.id("id"),
            existing == nil || (existing?.service == service && existing?.profileID == profile.id)
        else { throw WorkspaceStatus.invalid }
        var source = existing ?? LiveFolderSource(service: service)
        source.profileID = profile.id
        let attached = space.folders.first { $0.live?.connectionID == source.connectionID }
        var force = false
        var changeSecret = false
        var credential: LiveFolderCredential?
        switch op {
        case "liveSave":
            let raw = input.string("url").trimmingCharacters(in: .whitespacesAndNewlines)
            let secret = input.string("token").trimmingCharacters(in: .whitespacesAndNewlines)
            let user = input.string("user").trimmingCharacters(in: .whitespacesAndNewlines)
            source.site = nil
            source.sessionURL = nil
            source.feeds = []
            if service == .feeds {
                source.feeds = try input.string("feeds").split(whereSeparator: \.isNewline).map { line in
                    guard let url = URL(string: line.trimmingCharacters(in: .whitespaces)) else {
                        throw LiveFolderAPIError.invalid
                    }
                    return url
                }
            } else if input.flag("session") {
                guard let url = URL(string: raw), secret.isEmpty,
                    let account = LiveFolderWebsiteQuery.accountURL(url, service: service)
                else { throw LiveFolderAPIError.invalid }
                source.sessionURL = account
                if service == .jira || service == .gitlab { source.site = account }
                guard !LiveFolderWebsiteQuery.queries(for: source).isEmpty else { throw LiveFolderAPIError.invalid }
                changeSecret = existing != nil && existing?.sessionURL == nil
            } else {
                if !raw.isEmpty {
                    guard let site = URL(string: raw) else { throw LiveFolderAPIError.invalid }
                    source.site = site
                }
                guard space.protection == nil, !user.contains(":"), user.utf8.count <= 512,
                    !user.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                    !secret.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
                else { throw LiveFolderAPIError.credentials }
                if !secret.isEmpty {
                    credential = LiveFolderCredential(secret: secret, user: user)
                    changeSecret = true
                } else if existing == nil || existing?.site != source.site || existing?.sessionURL != nil {
                    throw LiveFolderAPIError.credentials
                }
            }
            if source.sessionURL != existing?.sessionURL { source.sessionIdentity = nil }
            source.activityPeriod = LiveFolderActivityPeriod(rawValue: input.string("period"))
            source.includeAssigned = input.flag("assigned")
            source.includeMentions = input.flag("mentions")
            source.includeAuthored = input.flag("authored")
            source.includeReviews = input.flag("reviews")
            source.includeIssues = input.flag("issues")
            source.includePullRequests = input.flag("pulls")
            source.paused = false
            source.revision = UUID()
            force = true
        case "addExisting":
            guard existing != nil, attached == nil else { throw WorkspaceStatus.invalid }
            force = !source.paused
        case "refresh":
            guard attached != nil, !source.paused else { throw WorkspaceStatus.invalid }
            reads.schedule(source)
            return
        case "restore":
            guard attached != nil else { throw WorkspaceStatus.invalid }
            source.dismissedItems = []
            source.revision = UUID()
            force = !source.paused
        case "pause", "disconnect":
            guard existing != nil else { throw WorkspaceStatus.invalid }
            changeSecret = op == "disconnect" && source.sessionURL == nil && service != .feeds
            source.paused = op == "disconnect" || !source.paused
            source.revision = UUID()
            force = !source.paused
        default: throw WorkspaceStatus.invalid
        }
        guard source.isValid,
            !space.folders.contains(where: {
                $0.live?.service == service && $0.live?.connectionID != source.connectionID
            })
        else { throw LiveFolderAPIError.invalid }
        let previous = try changeSecret ? DesktopLiveSecrets(existing ?? source).load() : nil
        if changeSecret { try DesktopLiveSecrets(source).store(credential) }
        do {
            try owner.mutate { workspace in
                guard workspace.spaces.first(where: { $0.id == space.id })?.profileID == profile.id else {
                    throw WorkspaceStatus.invalid
                }
                if op == "restore" || op == "addExisting" || (existing == nil && op == "liveSave") {
                    guard workspace.configureLiveFolder(source, inSpace: space.id) != nil else {
                        throw WorkspaceStatus.invalid
                    }
                } else if !workspace.configureLiveConnection(source, profile: profile.id) {
                    throw WorkspaceStatus.invalid
                }
            }
        } catch {
            if changeSecret { try DesktopLiveSecrets(existing ?? source).store(previous) }
            throw error
        }
        reads.retire(source)
        if force { reads.schedule(source) }
        if op == "disconnect" { reads.status[source.connectionID] = "Disconnected. Existing pins are still available." }
    }
}
