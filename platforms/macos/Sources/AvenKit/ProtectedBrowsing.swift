import AppKit
import AvenBridge
import AvenCore
import Combine

extension AvenStore {
    package var privateWindowProfile: AvenProfile? {
        let available = workspace.profiles.filter { workspace.protectedSpace(forProfile: $0.id) == nil }
        return available.first { $0.id == space.profileID } ?? available.first
    }

    func queueProtectedNavigation(_ input: String, addingSplit: Bool) -> Bool {
        guard isSpaceLocked(workspace.selectedSpaceID), let protection = space.protection else { return false }
        pendingProtectedNavigation.append((space.id, protection, input, addingSplit))
        librarySection = nil
        return true
    }

    func resumeProtectedNavigation() {
        let pending = pendingProtectedNavigation
        pendingProtectedNavigation.removeAll()
        commandBarEditsCurrentTab = false
        for request in pending where request.space == space.id && request.protection == space.protection {
            navigate(request.input, addingSplit: request.addingSplit)
        }
    }

    public var presentationWorkspace: Workspace {
        let visible = workspace.hidingLockedSpaces(
            Set(workspace.spaces.filter { !privateSpaces.isUnlocked($0) }.map(\.id)))
        return regularWindows?.presentation(visible, for: self) ?? visible
    }

    public func isSpaceLocked(_ id: UUID) -> Bool {
        workspace.spaces.first(where: { $0.id == id }).map { !privateSpaces.isUnlocked($0) } ?? true
    }

    public func isProfileAccessible(_ id: UUID) -> Bool {
        workspace.protectedSpace(forProfile: id).map { privateSpaces.isUnlocked($0) } ?? true
    }
    public var allProtectedSpacesUnlocked: Bool { workspace.spaces.allSatisfy(privateSpaces.isUnlocked) }

    func privateSpaceAccessDidChange() {
        spaceVPN.reconcile()
        dynamicEssentials.reconcile()
        liveFolders.cancelUnavailable()
        smartPages.reconcile()
        if self === engineOwner { sealLockedStorage() }
        if let regularWindows { regularWindows.protectionDidChange() } else { refreshProtectedContent() }
    }

    func reconcileSnapshotSessions() {
        guard snapshotSessions.isActive else { return }
        // Replacing the list can remove the selected Space before the new
        // selection arrives. Treat a missing Space as locked before looking up its tab.
        let selected = workspace.selectedSpaceID
        guard !isSpaceLocked(selected), isProfileAccessible(selectedProfileID) else {
            snapshotSessions.reset()
            return
        }
        snapshotSessions.reconcile(space: selected, profile: selectedProfileID)
    }

    func refreshProtectedContent() {
        reconcileSnapshotSessions()
        reconcileExtensionPanel()
        reconcileTabSelection(previous: workspace)
        discardLockedProfileSettings()
        mediaLibrary.closePreview(animated: false)
        if self === engineOwner {
            clipboard.removeProfiles(Set(workspace.spaces.filter { !privateSpaces.isUnlocked($0) }.map(\.profileID)))
            downloads.excludeProfiles(Set(workspace.spaces.filter { !privateSpaces.isUnlocked($0) }.map(\.profileID)))
            for (id, page) in pages {
                if let profile = workspace.profile(forTab: id) { page.accessLocked = !isProfileAccessible(profile) }
                if page.accessLocked { pageLoads[id] = nil }
            }
            observeAccessibleProfiles()
        }
        if isSpaceLocked(workspace.selectedSpaceID) {
            commandBarPresented = false
            selectingScreenshotRegion = false
            sitePicker = nil
            downloads.select(nil)
            dismissFind(focusPage: false)
            closeReader()
        }
        if let article = readerArticle, let profile = workspace.profile(forTab: article.tabID),
            !isProfileAccessible(profile)
        {
            closeReader()
        }
        protectedAccessChanged?()
        if let selected = workspace.spaces[spaceIndex].selectedTabID { hoveredLinkChanged?(selected, nil) }
        refreshWindowPages()
        objectWillChange.send()
    }

    func observeProfileIfNeeded(_ id: UUID) {
        guard !observedDownloadProfiles.contains(id) || deferredProfileSettings.contains(id),
            !isPrivate, !isShutDown, let engine, engine.bridgeVersion == AVBridgeVersion,
            isProfileAccessible(id), workspace.profiles.contains(where: { $0.id == id })
        else { return }
        if observedDownloadProfiles.insert(id).inserted {
            engine.observeDownloads(forProfiles: [id.uuidString])
        }
        deferredProfileSettings.remove(id)
        if engineProfileSettings[id] == nil { refreshProfileSettings(id) }
    }

    func observeAccessibleProfiles(deferInactiveSettings: Bool = false) {
        guard !isPrivate, !isShutDown, let engine, engine.bridgeVersion == AVBridgeVersion else { return }
        let allowed = Set(workspace.profiles.filter { isProfileAccessible($0.id) }.map(\.id))
        let added = allowed.subtracting(observedDownloadProfiles)
        if !added.isEmpty {
            observedDownloadProfiles.formUnion(added)
            engine.observeDownloads(forProfiles: added.map(\.uuidString))
        }
        for id in allowed where engineProfileSettings[id] == nil {
            if deferInactiveSettings && id != workspace.spaces[spaceIndex].profileID {
                deferredProfileSettings.insert(id)
            } else {
                refreshProfileSettings(id)
            }
        }
    }

    func installProtectionObservers() -> Set<AnyCancellable> {
        guard !isPrivate else { return [] }
        let workspace = NSWorkspace.shared.notificationCenter
        var observers = Set<AnyCancellable>()
        if engine?.supportsEncryptedProfileStorage == true {
            protectedSleep = ProtectedSleepObserver(
                willSleep: { [weak self] in self?.privateSpaces.systemWillSleep() },
                waitForSealing: { [weak self] in await self?.waitForProtectedStorage() },
                didWake: { [weak self] in self?.privateSpaces.systemDidWake() },
                expired: { [weak self] in self?.privateSpaces.report(SpaceStorageError.busy) })
            if protectedSleep == nil {
                error =
                    "Aven couldn’t register for sleep protection. Private Spaces still lock, but sleep cannot wait for sealing."
            }
        }
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.screensDidSleepNotification,
        ] {
            workspace.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated {
                    if name == NSWorkspace.willSleepNotification {
                        self?.privateSpaces.systemWillSleep()
                    } else {
                        self?.privateSpaces.lockAll()
                    }
                }
            }.store(in: &observers)
        }
        workspace.publisher(for: NSWorkspace.didWakeNotification).receive(on: DispatchQueue.main).sink {
            [weak self] _ in
            MainActor.assumeIsolated { self?.privateSpaces.systemDidWake() }
        }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.privateSpaces.applicationResignedActive() }
            }.store(in: &observers)
        return observers
    }

    func waitForProtectedStorage() async {
        while !Task.isCancelled {
            sealLockedStorage()
            if privateStorage?.sessions.isEmpty != false, privateStorage?.isOpening != true,
                protectionChanges.isEmpty, storageSealingTasks.isEmpty
            {
                return
            }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
        }
    }
}
