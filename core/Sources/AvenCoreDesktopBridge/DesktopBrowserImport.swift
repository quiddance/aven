import AvenCore
import Foundation

private final class DesktopBrowserImport {
    var additions = BrowserImportBatch()
    weak var owner: DesktopWorkspace?
    var sealed = false
    var firefoxTarget: (space: UUID, profile: UUID)?
    var setup = false
    var diaReview: DiaPinReview?
    var selectedPins = Set<UUID>()
    var extensionReview = BrowserExtensionReview()
    var diaProfiles: DiaProfileReview?
    var assignments = [UUID: String]()
    weak var committed: DesktopWorkspace?
    var pendingHistory = Set<UUID>()
}

@c(aven_core_browser_import_setup)
public func desktopBrowserImportSetup(_ workspace: UnsafeMutableRawPointer?) -> Int32 {
    guard let workspace else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    guard !owner.visiting, let snapshot = owner.rawSnapshot else { return 0 }
    return BrowserStartup.destination(
        engineAvailable: true, previewUpdate: false,
        onboardingPending: owner.file.created || snapshot.onboardingPending == true, startupError: false, smoke: false)
        == .onboarding ? 1 : 0
}

@c(aven_core_browser_import_candidate)
public func desktopBrowserCandidate(_ name: UnsafePointer<CChar>?, _ standard: Int32) -> Int32 {
    guard let name, let entry = String(validatingCString: name), !BrowserFolderLayout.reserved(entry)
    else { return 0 }
    if standard == 2 { return 1 }
    guard standard == 0 || standard == 1, ArcSidebarImport.validProfileDirectory(entry), entry.lowercased() != "network"
    else { return 0 }
    return standard == 0 || BrowserProfileSelection.standardChromiumName(entry) != nil ? 1 : 0
}

@c(aven_core_browser_import_snapshot_time)
public func desktopBrowserImportSnapshotTime(_ name: UnsafePointer<CChar>?) -> Int64 {
    guard let name, let entry = String(validatingCString: name) else { return 0 }
    return ChromiumSessionImport.timestamp(entry) ?? 0
}

// Only this stage accepts source bytes. Failed reads leave earlier accepted files intact.
@c(aven_core_browser_import_add)
public func desktopBrowserImportAdd(
    _ output: UnsafeMutablePointer<UnsafeMutableRawPointer?>?, _ format: Int32, _ name: UnsafePointer<CChar>?,
    _ bytes: UnsafePointer<UInt8>?, _ count: Int32,
    _ prefs: UnsafePointer<UInt8>?, _ prefsCount: Int32, _ containers: UnsafePointer<UInt8>?, _ containersCount: Int32,
    _ gecko: UnsafeMutableRawPointer? = nil
) -> Int32 {
    guard count <= BookmarkImport.maximumFileSize, prefsCount <= 4 * 1024 * 1024, containersCount <= 1024 * 1024
    else { return -1 }
    guard let output, let format = BrowserImportBatch.Format(rawValue: format),
        let name, let label = String(validatingCString: name),
        (format == .database || format == .databaseWithVisits) ? count == 0 : (bytes != nil && count > 0),
        prefsCount >= 0, containersCount >= 0,
        format != .firefox || (gecko == nil && prefs == nil && prefsCount == 0),
        format != .chromiumTabs
            || (gecko == nil && prefs == nil && prefsCount == 0 && containers == nil && containersCount == 0)
    else { return 0 }
    let draft =
        output.pointee.map { Unmanaged<DesktopBrowserImport>.fromOpaque($0).takeUnretainedValue() }
        ?? DesktopBrowserImport()
    guard !draft.sealed, draft.diaProfiles == nil, draft.firefoxTarget == nil else { return 0 }
    do {
        try draft.additions.add(
            format: format, name: label, data: bytes.map { Data(bytes: $0, count: Int(count)) } ?? Data(),
            preferences: prefs.map { Data(bytes: $0, count: Int(prefsCount)) },
            containers: containers.map { Data(bytes: $0, count: Int(containersCount)) },
            gecko: gecko.map { Unmanaged<DesktopBookmarkImport>.fromOpaque($0).takeUnretainedValue().bookmarks })
    } catch let empty as BrowserImportBatch.NoPins {
        // AVEN_BROWSER_NO_PINS plus the number of unsupported entries.
        return 3 + Int32(empty.skipped)
    } catch WorkspaceMigrationError.oversizedFile {
        return -1
    } catch WorkspaceMigrationError.unreadableFile {
        return 2
    } catch { return 0 }
    if output.pointee == nil { output.pointee = Unmanaged.passRetained(draft).toOpaque() }
    return 1
}

// Only a separately chosen portable link file can create an archive draft.
// It cannot receive source profile data or opt into browsing history.
@c(aven_core_browser_import_archive)
public func desktopBrowserImportArchive(
    _ format: Int32, _ bytes: UnsafePointer<UInt8>?, _ count: Int32
) -> UnsafeMutableRawPointer? {
    guard let bytes, count > 0, count <= BookmarkImport.maximumFileSize,
        let source = DesktopBookmarkFile(rawValue: format),
        let bookmarks = try? source.read(Data(bytes: bytes, count: Int(count))),
        let plan = BrowserImportBatch(archive: bookmarks)
    else { return nil }
    let draft = DesktopBrowserImport()
    draft.additions = plan
    return Unmanaged.passRetained(draft).toOpaque()
}

@c(aven_core_browser_import_layout)
public func desktopBrowserImportLayout(
    _ handle: UnsafeMutableRawPointer?, _ preserved: UnsafeMutablePointer<Int32>?,
    _ separate: UnsafeMutablePointer<Int32>?, _ archive: UnsafeMutablePointer<Int32>?,
    _ excess: UnsafeMutablePointer<Int32>?
) -> Int32 {
    guard let handle, let preserved, let separate, let archive, let excess else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard let owner = draft.owner, !owner.visiting else { return 0 }
    let counts = draft.additions.splitCounts
    preserved.pointee = Int32(counts.preserved)
    separate.pointee = Int32(counts.separate)
    archive.pointee = Int32(draft.additions.archiveCount)
    excess.pointee = Int32(draft.additions.excess)
    return 1
}

public typealias DesktopBrowserSource =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?
    ) -> Void

@c(aven_core_browser_import_source)
public func desktopBrowserImportSource(
    _ handle: UnsafeMutableRawPointer?, _ sink: UnsafeMutableRawPointer?, _ visit: DesktopBrowserSource?
) -> Int32 {
    guard let handle, let visit else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.sealed else { return 0 }
    if let profile = draft.additions.historyDestination {
        profile.uuidString.withCString { visit(sink, $0, nil) }
    }
    for url in draft.additions.iconTargets.keys { url.withCString { visit(sink, nil, $0) } }
    return 1
}

// Only query immediately after an accepted source, before sealing the plan.
// The existing bookmark projection omits sample titles and URLs.
@c(aven_core_browser_import_bookmark_summary)
public func desktopBrowserBookmarkSummary(
    _ handle: UnsafeMutableRawPointer?, _ sink: UnsafeMutableRawPointer?, _ visit: DesktopBookmarkSummary?
) -> Int32 {
    guard let handle, let visit else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.sealed, let summary = draft.additions.bookmarkSummary else { return 0 }
    visit(sink, Int32(summary.pins), Int32(summary.folders), Int32(summary.duplicates), Int32(summary.skipped))
    return 1
}

public typealias DesktopExtensionListing =
    @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, Int32) -> Void

// Called on the detached worker for a newly accepted Chromium source.
// Only projected labels and identifiers survive this call.
@c(aven_core_browser_import_extension_listings)
public func desktopBrowserExtensionListings(
    _ handle: UnsafeMutableRawPointer?, _ first: UnsafePointer<UInt8>?, _ firstSize: Int32,
    _ second: UnsafePointer<UInt8>?, _ secondSize: Int32, _ sink: UnsafeMutableRawPointer?,
    _ visit: DesktopExtensionListing?
) -> Int32 {
    guard let handle, let visit, firstSize > 0 || secondSize > 0 else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.sealed, let profile = draft.additions.historyDestination else { return 0 }
    var entries = [String: [String: Any]]()
    for (bytes, size) in [(first, firstSize), (second, secondSize)] {
        if bytes == nil && size == 0 { continue }
        guard let bytes, (1...16 * 1024 * 1024).contains(size),
            ChromiumExtensionMetadata.merge(Data(bytes: bytes, count: Int(size)), into: &entries)
        else { return 0 }
    }
    let listings = ChromiumExtensionMetadata.listings(entries)
    let start = draft.extensionReview.rows.count
    guard draft.extensionReview.append(listings, to: profile) else { return 0 }
    for (offset, item) in listings.enumerated() {
        item.id.withCString { id in
            item.listingName.withCString { name in
                visit(
                    sink, Int32(start + offset), id, name, item.stateKnown ? (item.disabled ? 0 : 1) : -1,
                    item.storeEligible ? 1 : 0)
            }
        }
    }
    return 1
}

@c(aven_core_browser_import_extension_choices)
public func desktopBrowserExtensionChoices(
    _ handle: UnsafeMutableRawPointer?, _ positions: UnsafePointer<Int32>?, _ count: Int32,
    _ sink: UnsafeMutableRawPointer?, _ visit: DesktopBrowserSpace?
) -> Int32 {
    guard let handle, let visit, (0...256).contains(count), count == 0 || positions != nil else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard draft.sealed, let owner = draft.owner, !owner.visiting, !draft.extensionReview.rows.isEmpty else { return 0 }
    let selected = Array(UnsafeBufferPointer(start: positions, count: Int(count)))
    guard draft.extensionReview.select(selected, in: draft.additions.spaces) else { return 0 }
    owner.visiting = true
    defer { owner.visiting = false }
    return visitSpaces(draft, sink, visit)
}

@c(aven_core_browser_import_icon)
public func desktopBrowserImportIcon(
    _ handle: UnsafeMutableRawPointer?, _ address: UnsafePointer<CChar>?, _ png: UnsafePointer<UInt8>?, _ count: Int32
) -> Int32 {
    guard let handle, let address, let key = String(validatingCString: address), let png, (1...65_536).contains(count)
    else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.sealed else { return 0 }
    return draft.additions.attachIcon(Data(bytes: png, count: Int(count)), to: key) ? 1 : 0
}

public typealias DesktopBrowserSpace =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32, Int32, Int32, Int32, Int32, Int32,
        Int32
    ) -> Void

public typealias DesktopBrowserSpaceChoice =
    @convention(c) (UnsafeMutableRawPointer?, Int32, Int32) -> Void

// Position zero reads, -1 edits all, and positive positions refer to the
// original one-based scan. Summaries contain only destinations to be saved.
@c(aven_core_browser_import_spaces)
public func desktopBrowserImportSpaces(
    _ handle: UnsafeMutableRawPointer?, _ position: Int32, _ checked: Int32,
    _ sink: UnsafeMutableRawPointer?, _ row: DesktopBrowserSpaceChoice?, _ summary: DesktopBrowserSpace?
) -> Int32 {
    guard let handle, let row, let summary, checked == 0 || checked == 1 else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard let owner = draft.owner, !owner.visiting,
        draft.additions.selectSpace(Int(position), included: checked == 1)
    else { return 0 }
    owner.visiting = true
    defer { owner.visiting = false }
    if position != 0 { draft.diaReview = draft.additions.selectedDiaReview }
    for (index, space) in draft.additions.spaces.enumerated() {
        row(sink, Int32(index + 1), draft.additions.excludedSpaces.contains(space.id) ? 0 : 1)
    }
    return visitSpaces(draft, sink, summary, selectedOnly: true)
}

// Set a destination before review. No binding can be changed after sealing.
@c(aven_core_browser_import_firefox_target)
public func desktopBrowserImportFirefoxTarget(
    _ handle: UnsafeMutableRawPointer?, _ space: UnsafePointer<CChar>?, _ profile: UnsafePointer<CChar>?
) -> Int32 {
    guard let handle, let space, let profile,
        let spaceID = String(validatingCString: space).flatMap(UUID.init(uuidString:)),
        let profileID = String(validatingCString: profile).flatMap(UUID.init(uuidString:))
    else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.sealed, draft.firefoxTarget == nil, draft.additions.canReuseFirefoxProfile else { return 0 }
    draft.firefoxTarget = (spaceID, profileID)
    return 1
}

@c(aven_core_browser_import_apply)
public func desktopBrowserImportApply(
    _ workspace: UnsafeMutableRawPointer?, _ handle: UnsafeMutableRawPointer?, _ commit: Int32,
    _ sink: UnsafeMutableRawPointer?, _ visit: DesktopBrowserSpace?
) -> Int32 {
    guard let workspace, let handle else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !owner.visiting, let workspace = owner.snapshot, !draft.additions.spaces.isEmpty else { return 0 }
    // Setup creates isolated profiles only from a Dia export or Firefox selection.
    let setup = commit == 2 || commit == 3
    guard !setup || draft.additions.diaLayout != nil || (draft.additions.firefoxOnly && draft.firefoxTarget == nil)
    else { return 0 }
    if let target = draft.firefoxTarget {
        guard
            DesktopBookmarkImport.destinations(in: owner).contains(where: {
                $0.0.id == target.space && $0.1.id == target.profile
            })
        else { return 0 }
    }
    let action = setup ? commit - 2 : commit
    if action == 1 {
        let batch = draft.additions
        guard draft.owner === owner, !batch.firefoxOnly || draft.setup == setup,
            !batch.selectedProfiles.isEmpty || batch.firefoxDestination != nil
        else { return 0 }
        draft.owner = nil
        do {
            try owner.mutate { state in
                guard batch.canAppend(to: owner.protectedAccess.presentation(state)) else {
                    throw WorkspaceStatus.invalid
                }
                guard
                    let spaces = draft.extensionReview.applying(to: batch.spacesForImport(pinning: draft.selectedPins))
                else { throw WorkspaceStatus.invalid }
                state.profiles += batch.selectedProfiles
                state.spaces += spaces
                if batch.archiveCount > 0 {
                    if state.archivedTabs == nil { state.archivedTabs = [] }
                    state.archivedTabs?.append(contentsOf: batch.archivedTabs())
                }
            }
            draft.committed = owner
            draft.pendingHistory = batch.historyProfiles.intersection(batch.selectedProfiles.map(\.id))
            return 1
        } catch { return 0 }
    }
    guard action == 0, let visit else { return 0 }
    if draft.sealed {
        // Back can reopen the same detached export, never a different owner.
        guard draft.additions.allowsSpaceSelection || draft.additions.archiveCount > 0, draft.owner === owner
        else { return 0 }
    } else {
        if let target = draft.firefoxTarget {
            guard draft.additions.assignFirefoxProfile(space: target.space, profile: target.profile, in: workspace)
            else { return 0 }
        }
        draft.additions.prepareNames(in: workspace)
        if let layout = draft.additions.diaLayout {
            draft.diaReview = DiaPinReview(layout)
            if draft.diaProfiles == nil { draft.diaProfiles = DiaProfileReview(layout: layout, sources: []) }
        }
        draft.sealed = true
    }
    owner.visiting = true
    defer { owner.visiting = false }
    guard visitSpaces(draft, sink, visit) == 1 else { return 0 }
    draft.setup = setup
    draft.owner = owner
    return 1
}

private func visitSpaces(
    _ draft: DesktopBrowserImport, _ sink: UnsafeMutableRawPointer?, _ visit: DesktopBrowserSpace,
    selectedOnly: Bool = false
) -> Int32 {
    let batch = draft.additions
    guard let spaces = draft.extensionReview.applying(to: batch.spaces) else { return 0 }
    let profileCount = selectedOnly ? batch.selectedProfiles.count : batch.profiles.count
    for (index, space) in spaces.enumerated() {
        if selectedOnly, batch.excludedSpaces.contains(space.id) { continue }
        // Full review rows must retain pin counts for unchecked Spaces even
        // while those occurrences are absent from the editable pin list.
        let added =
            batch.diaLayout?.spaces[index].space.tabs.lazy.filter {
                draft.selectedPins.contains($0.id)
            }.count ?? 0
        guard
            let profileName = batch.firefoxDestination?.profileName
                ?? batch.profiles.first(where: { $0.id == space.profileID })?.name
        else { return 0 }
        let counts = BrowserSpaceCounts(space)
        space.name.withCString { title in
            profileName.withCString { name in
                visit(
                    sink, title, name, Int32(counts.essentials), Int32(counts.pins + added), Int32(counts.tabs - added),
                    Int32(counts.folders), Int32(profileCount), Int32(batch.duplicates), Int32(batch.skipped))
            }
        }
    }
    return 1
}

// Bind a single, bounded list of directory names to this export before
// preview. Metadata alone never creates a selectable source.
@c(aven_core_browser_import_dia_sources)
public func desktopBrowserImportDiaSources(
    _ handle: UnsafeMutableRawPointer?, _ names: UnsafePointer<UnsafePointer<CChar>?>?, _ count: Int32,
    _ bytes: UnsafePointer<UInt8>?, _ size: Int32
) -> Int32 {
    guard let handle, let names, (1...256).contains(count), (0...8 * 1024 * 1024).contains(size),
        bytes != nil || size == 0
    else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard !draft.sealed, draft.diaProfiles == nil, let layout = draft.additions.diaLayout else { return 0 }
    let cache = BrowserProfileSelection.profileNames(bytes.map { Data(bytes: $0, count: Int(size)) })
    var seen = Set<String>()
    var sources = [(id: String, name: String)]()
    for index in 0..<Int(count) {
        guard let raw = names[index], let directory = String(validatingCString: raw),
            let id = BrowserProfileSelection.standardChromiumName(directory), seen.insert(id).inserted
        else { return 0 }
        let name = BrowserProfileSelection.profileLabel(cache[id] ?? cache[directory], fallback: id, id: id)
        sources.append((id, "Dia — \(name)"))
    }
    draft.diaProfiles = DiaProfileReview(layout: layout, sources: sources)
    return 1
}

public typealias DesktopDiaProfile =
    @convention(c) (UnsafeMutableRawPointer?, Int32, Int32, UnsafePointer<CChar>?) -> Void

// Synchronous UI-thread projection. Position -1 resets links only, 0 reads,
// and positive positions edit a single Space. Zero represents a separate profile.
@c(aven_core_browser_import_dia_profiles)
public func desktopBrowserImportDiaProfiles(
    _ handle: UnsafeMutableRawPointer?, _ position: Int32, _ option: Int32,
    _ sink: UnsafeMutableRawPointer?, _ visit: DesktopDiaProfile?, _ summary: DesktopBrowserSpace?
) -> Int32 {
    guard let handle, let visit, let summary else { return 0 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard let owner = draft.owner, !owner.visiting, let workspace = owner.snapshot,
        let review = draft.diaProfiles, let layout = draft.additions.diaLayout,
        (-1...layout.spaces.count).contains(Int(position)), (0...review.options.count).contains(Int(option)),
        position > 0 || option == 0
    else { return 0 }
    owner.visiting = true
    defer { owner.visiting = false }
    if position != 0 {
        var choices = draft.assignments
        if position < 0 {
            choices.removeAll()
        } else {
            let index = Int(position) - 1
            guard !draft.additions.excludedSpaces.contains(draft.additions.spaces[index].id) else { return 0 }
            let id = layout.spaces[index].space.id
            choices[id] = option == 0 ? nil : review.options[Int(option) - 1].id
        }
        guard let updated = draft.additions.assigningDiaProfiles(choices, review: review, in: workspace)
        else { return 0 }
        draft.additions = updated
        draft.assignments = choices
    }
    for (index, source) in review.options.enumerated() {
        source.name.withCString { visit(sink, 0, Int32(index + 1), $0) }
    }
    for (index, space) in layout.spaces.enumerated() {
        let id = draft.assignments[space.space.id]
        let selection = review.options.firstIndex { $0.id == id }.map { $0 + 1 } ?? 0
        visit(sink, Int32(index + 1), Int32(selection), nil)
    }
    return visitSpaces(draft, sink, summary)
}

public typealias DesktopDiaPin =
    @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>, Int32) -> Void

// A single UI-thread call optionally edits one occurrence, then projects
// at most one page. All text is borrowed for the synchronous callback only.
@c(aven_core_browser_import_dia_pins)
public func desktopBrowserImportDiaPins(
    _ handle: UnsafeMutableRawPointer?, _ offset: Int32, _ position: Int32, _ checked: Int32,
    _ selected: UnsafeMutablePointer<Int32>?, _ sink: UnsafeMutableRawPointer?, _ row: DesktopDiaPin?,
    _ summary: DesktopBrowserSpace?
) -> Int32 {
    guard let handle, let selected else { return -1 }
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard let owner = draft.owner, !owner.visiting, let review = draft.diaReview,
        offset >= 0, offset % 10 == 0, offset == 0 || offset < review.entries.count,
        checked == 0 || checked == 1, position >= 0, position <= review.entries.count
    else { return -1 }
    owner.visiting = true
    defer { owner.visiting = false }
    if position > 0 {
        let id = review.entries[Int(position) - 1].id
        if checked == 1 {
            draft.selectedPins.insert(id)
        } else {
            draft.selectedPins.remove(id)
        }
    }
    selected.pointee = Int32(review.selectedCounts(draft.selectedPins).values.reduce(0, +))
    if let row {
        for entry in review.entries.dropFirst(Int(offset)).prefix(10) {
            entry.address.withCString { address in
                entry.spaceName.withCString { space in
                    row(sink, Int32(entry.position), address, space, draft.selectedPins.contains(entry.id) ? 1 : 0)
                }
            }
        }
    }
    if let summary, visitSpaces(draft, sink, summary) != 1 { return -1 }
    return Int32(review.entries.count)
}

// Only newly created profiles of this committed selection can accept the
// corresponding history. Each destination is admitted once, never on review.
@c(aven_core_browser_import_history)
public func desktopBrowserImportHistory(
    _ workspace: UnsafeMutableRawPointer?, _ handle: UnsafeMutableRawPointer?, _ profile: UnsafePointer<CChar>?
) -> Int32 {
    guard let workspace, let handle, let profile, let id = UUID(uuidString: String(cString: profile)) else { return 0 }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(workspace).takeUnretainedValue()
    let draft = Unmanaged<DesktopBrowserImport>.fromOpaque(handle).takeUnretainedValue()
    guard draft.committed === owner, !owner.visiting, owner.profileIsAccessible(id),
        draft.pendingHistory.remove(id) != nil
    else { return 0 }
    return 1
}

@c(aven_core_browser_import_close)
public func desktopBrowserImportClose(_ handle: UnsafeMutableRawPointer?) {
    if let handle { Unmanaged<DesktopBrowserImport>.fromOpaque(handle).release() }
}
