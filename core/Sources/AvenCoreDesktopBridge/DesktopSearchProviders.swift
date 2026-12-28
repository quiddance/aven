import AvenCore
import Foundation

public typealias DesktopSearchProviderVisitor =
    @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Void

@c(aven_core_workspace_visit_search_providers)
public func visitDesktopSearchProviders(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?,
    _ visitor: DesktopSearchProviderVisitor?
) -> Int32 {
    guard let handle, let profile, let id = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
        let visitor
    else { return WorkspaceStatus.invalid.rawValue }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    var result = WorkspaceStatus.invalid
    owner.visitSnapshot { workspace in
        guard let profile = workspace.profiles.first(where: { $0.id == id }) else { return }
        for provider in (profile.preferences ?? ProfilePreferences()).searchProviders {
            provider.id.uuidString.withCString { id in
                provider.name.withCString { name in
                    provider.queryURL.withCString { visitor(context, id, name, $0) }
                }
            }
        }
        result = .ok
    }
    return result.rawValue
}

@c(aven_core_workspace_validate_search_provider)
public func validateDesktopSearchProvider(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ queryURL: UnsafePointer<CChar>?, _ canAdd: UnsafeMutablePointer<Int32>?,
    _ duplicate: UnsafeMutablePointer<Int32>?
) -> Int32 {
    guard let handle, let profile, let id = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
        let name, let title = String(validatingCString: name),
        let queryURL, let address = String(validatingCString: queryURL),
        let canAdd, let duplicate, canAdd != duplicate
    else { return WorkspaceStatus.invalid.rawValue }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    var result = WorkspaceStatus.invalid
    owner.visitSnapshot { workspace in
        guard let profile = workspace.profiles.first(where: { $0.id == id }) else { return }
        let preferences = profile.preferences ?? ProfilePreferences()
        duplicate.pointee = preferences.hasSearchProvider(named: title) ? 1 : 0
        canAdd.pointee = preferences.validatedProvider(title, address: address, editing: nil) != nil ? 1 : 0
        result = .ok
    }
    return result.rawValue
}

@c(aven_core_workspace_add_search_provider)
public func addDesktopSearchProvider(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ name: UnsafePointer<CChar>?,
    _ queryURL: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    do {
        guard let handle, let profile, let id = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
            let name, let title = String(validatingCString: name),
            let queryURL, let address = String(validatingCString: queryURL)
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let provider = try owner.mutate { workspace in
            guard let profile = workspace.profiles.first(where: { $0.id == id }),
                let provider = (profile.preferences ?? ProfilePreferences()).validatedProvider(
                    title, address: address, editing: nil),
                workspace.updateProfilePreferences(id, { $0.searchProviders.append(provider) })
            else { throw WorkspaceStatus.invalid }
            return provider
        }
        outcome(.ok, status: status, error: error)
        return copyString(provider.id.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

@c(aven_core_workspace_remove_search_provider)
public func removeDesktopSearchProvider(
    _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?, _ provider: UnsafePointer<CChar>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    let result: WorkspaceStatus
    do {
        guard let handle, let profile, let id = String(validatingCString: profile).flatMap(UUID.init(uuidString:)),
            let provider, let target = String(validatingCString: provider).flatMap(UUID.init(uuidString:))
        else { throw WorkspaceStatus.invalid }
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        try owner.mutate { workspace in
            guard let profile = workspace.profiles.first(where: { $0.id == id }),
                (profile.preferences ?? ProfilePreferences()).searchProviders.contains(where: { $0.id == target }),
                workspace.updateProfilePreferences(id, { $0.searchProviders.removeAll { $0.id == target } })
            else { throw WorkspaceStatus.invalid }
        }
        result = .ok
    } catch let failure {
        result = failure as? WorkspaceStatus ?? .ioError
    }
    outcome(result, status: nil, error: error)
    return result.rawValue
}
