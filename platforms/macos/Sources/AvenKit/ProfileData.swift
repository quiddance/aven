import AvenBridge
import AvenCore
import Foundation

extension AvenStore {
    package func usesProfileData(_ profile: UUID) -> Bool {
        profileStorageAvailable && !isPrivate && !isShutDown && !engineOwner.isShutDown
            && workspace.protectedSpace(forProfile: profile) == nil
            && workspace.profiles.contains { $0.id == profile }
    }

    public func recordProfileVisit(_ url: URL, title: String, visited: Double, page: AVPage, profile: String) -> Bool {
        guard let profile = UUID(uuidString: profile), usesProfileData(profile) else { return false }
        guard let id = UUID(uuidString: page.identifier), !page.accessLocked else { return true }
        if let active = pages[id] {
            guard active === page, self.profile(forTab: id) == profile else { return true }
        } else if workspace.glances?.contains(where: { $0.id == id && $0.profileID == profile }) != true {
            return false
        }
        storeVisit(url, title: title, time: visited, profile: profile)
        return true
    }

    func storeVisit(_ url: URL, title: String, time: Double, profile: UUID, isTitleUpdate: Bool = false) {
        guard usesProfileData(profile) else { return }
        let history = localProfiles.history
        Task {
            do {
                try await history.record(
                    url, title: title, profile: profile, visitedAt: Date(timeIntervalSince1970: time),
                    isTitleUpdate: isTitleUpdate)
            } catch { showToast("Visit couldn’t be saved to history", symbol: "clock") }
        }
    }

    package func clearProfileHistory(_ profile: UUID) {
        guard usesProfileData(profile) else { return }
        Task {
            do {
                try await localProfiles.history.clear(profile: profile)
                localProfiles.historyRevision = UUID()
                showToast("Recent history cleared", symbol: "clock")
            } catch { self.error = "Couldn’t clear recent history." }
        }
    }
}

extension AvenStore {
    package func historyPage(profile: UUID, query: String, offset: Int) async throws -> [HistoryMatch] {
        guard usesProfileData(profile) else { return [] }
        let rows = try await localProfiles.history.matches(query, profile: profile, limit: 101, offset: offset)
        return usesProfileData(profile) ? rows : []
    }

    package func openHistoryDestination(_ url: URL, profile: UUID) {
        guard historyProfile?.id == profile, usesProfileData(profile), NavigationInput.isAllowed(url) else { return }
        historyProfile = nil
        librarySection = nil
        openTab(url, profileID: profile == space.profileID ? nil : profile)
    }
}
