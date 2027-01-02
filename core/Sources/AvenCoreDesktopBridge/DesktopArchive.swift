import AvenCore
import Foundation

extension Workspace {
    func archiveRestoreStatus(_ record: ArchivedTab) -> WorkspaceStatus {
        archiveRestoreStatus(record, live: tabLocation(record.tab.id) != nil)
    }

    /// Match tabLocation's membership test in this exact snapshot, including any Space masking.
    /// The lookup is nonescaping and built only when a candidate needs a collision check.
    func withArchiveRestoreStatus<Result>(_ body: ((ArchivedTab) -> WorkspaceStatus) -> Result) -> Result {
        lazy var live = Set(spaces.lazy.flatMap { $0.tabs.lazy.map(\.id) })
        return body { record in archiveRestoreStatus(record, live: live.contains(record.tab.id)) }
    }

    private func archiveRestoreStatus(_ record: ArchivedTab, live: @autoclosure () -> Bool) -> WorkspaceStatus {
        guard profiles.contains(where: { $0.id == record.profileID }),
            record.tab.profileID.map({ $0 == record.profileID }) ?? true,
            !live()
        else { return .invalid }
        guard isDesktopPage(record.tab.url),
            redirectProfile(for: record.tab.url, originatingProfile: record.profileID, isPrivate: false) == nil
        else { return .unsupported }
        return .ok
    }

    mutating func restoreDesktopArchive(_ id: UUID, in profile: UUID) throws -> UUID {
        guard let record = archivedTabs?.first(where: { $0.id == id }), profiles.contains(where: { $0.id == profile })
        else { throw WorkspaceStatus.invalid }
        let status = archiveRestoreStatus(record)
        guard status == .ok else { throw status }
        guard profile == record.profileID else { throw WorkspaceStatus.unsupported }
        guard
            let target = restorationSpace(for: record)
                ?? addSpace(name: "Restored Tabs", profileID: profile, isPrivate: false),
            let tab = restoreArchivedTab(record, to: target),
            selectTab(tab, visitedAt: Date())
        else { throw WorkspaceStatus.invalid }
        return tab
    }
}

public typealias DesktopArchiveVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, Double, Int32
    ) -> Void

@c(aven_core_workspace_visit_archive)
public func visitWorkspaceArchive(
    _ handle: UnsafeMutableRawPointer?, _ query: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ visitor: DesktopArchiveVisitor?
) -> Int32 {
    guard let handle, let visitor,
        let query = query.map({ String(validatingCString: $0) }) ?? "",
        let profile = profile.map({ String(validatingCString: $0) }) ?? ""
    else { return WorkspaceStatus.invalid.rawValue }
    let filter = UUID(uuidString: profile)
    guard profile.isEmpty || filter != nil else { return WorkspaceStatus.invalid.rawValue }
    var status = WorkspaceStatus.invalid
    Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().visitSnapshot { workspace in
        guard filter.map({ id in workspace.profiles.contains(where: { $0.id == id }) }) ?? true else { return }
        status = .ok
        for record in workspace.archiveMatches(query) where filter == nil || record.profileID == filter {
            let available = workspace.archiveRestoreStatus(record) == .ok
            record.id.uuidString.withCString { id in
                record.tab.displayTitle.withCString { title in
                    (record.tab.url.host ?? "").withCString { host in
                        record.profileID.uuidString.withCString { profile in
                            visitor(
                                context, id, title, host, profile, record.closedAt.timeIntervalSince1970,
                                available ? 1 : 0)
                        }
                    }
                }
            }
        }
    }
    return status.rawValue
}

@c(aven_core_workspace_prepare_archive_restore)
public func prepareWorkspaceArchiveRestore(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?,
    _ profile: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, _ status: UnsafeMutablePointer<Int32>?
) -> UnsafeMutablePointer<CChar>? {
    profile?.pointee = nil
    outcome(.invalid, status: status, error: nil)
    guard let handle, let id, let idText = String(validatingCString: id), let id = UUID(uuidString: idText),
        let profile, let workspace = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue().snapshot,
        let record = workspace.archivedTabs?.first(where: { $0.id == id })
    else { return nil }
    let result = workspace.archiveRestoreStatus(record)
    outcome(result, status: status, error: nil)
    guard result == .ok else { return nil }
    profile.pointee = copyString(record.profileID.uuidString)
    return copyString(record.tab.url.absoluteString)
}

@c(aven_core_workspace_restore_archived_tab)
public func restoreWorkspaceArchivedTab(
    _ handle: UnsafeMutableRawPointer?, _ id: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?,
    _ status: UnsafeMutablePointer<Int32>?, _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let id, let idText = String(validatingCString: id), let id = UUID(uuidString: idText),
        let profile, let profileText = String(validatingCString: profile), let profile = UUID(uuidString: profileText)
    else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let tab = try owner.restoreArchive(id, profile: profile, from: nil)
        outcome(.ok, status: status, error: error)
        return copyString(tab.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}

// Optional owner-aware successor; the original primary-only export is unchanged.
@c(aven_core_workspace_restore_archived_tab_in_window)
public func restoreWorkspaceArchivedTabInWindow(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ id: UnsafePointer<CChar>?,
    _ profile: UnsafePointer<CChar>?, _ status: UnsafeMutablePointer<Int32>?,
    _ error: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let id, let idText = String(validatingCString: id), let id = UUID(uuidString: idText),
        let profile, let profileText = String(validatingCString: profile), let profile = UUID(uuidString: profileText)
    else {
        outcome(.invalid, status: status, error: error)
        return nil
    }
    do {
        let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
        let tab = try owner.restoreArchive(id, profile: profile, from: child.map(DesktopRegularWindow.fromHandle))
        outcome(.ok, status: status, error: error)
        return copyString(tab.uuidString)
    } catch let failure {
        outcome(failure as? WorkspaceStatus ?? .ioError, status: status, error: error)
        return nil
    }
}
