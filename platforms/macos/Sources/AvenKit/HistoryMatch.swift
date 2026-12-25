import AvenCore
import Foundation

public typealias HistoryMatch = AvenCore.HistoryMatch

extension AvenStore {
    package func commandBarClosedCandidates(matching query: String) -> some Sequence<AvenTab> {
        CommandBarResult.closedTabCandidates(
            matching: query, in: presentationWorkspace.archivedTabs ?? [], profileID: commandProfileID)
    }

    public func commandBarClosedTabs(matching query: String) -> [AvenTab] {
        CommandBarResult.closedTabs(
            matching: query, in: presentationWorkspace.archivedTabs ?? [], profileID: commandProfileID)
    }

    public func commandBarHistory(matching query: String) async throws -> [HistoryMatch] {
        try await commandBarHistory(matching: query, profileID: commandProfileID)
    }

    package func commandBarHistory(matching query: String, profileID: UUID) async throws -> [HistoryMatch] {
        guard !isPrivate, isProfileAccessible(profileID) else { return [] }
        var local: [HistoryMatch] = []
        var localFailure: Error?
        if usesProfileData(profileID) {
            do { local = try await localProfiles.history.suggestions(query, profile: profileID) } catch {
                localFailure = error
            }
        }
        guard isProfileAccessible(profileID), workspace.profiles.contains(where: { $0.id == profileID }) else {
            return []
        }
        guard let engine else {
            if let localFailure { throw localFailure }
            return ProfileHistory.ranked(local, legacy: [])
        }
        let profile = profileID.uuidString
        let (rows, failure) = await withCheckedContinuation { continuation in
            engine.history(matching: query.trimmingCharacters(in: .whitespacesAndNewlines), profile: profile) {
                rows, failure in continuation.resume(returning: (rows, failure))
            }
        }
        guard isProfileAccessible(profileID), workspace.profiles.contains(where: { $0.id == profileID }) else {
            return []
        }
        if let failure, local.isEmpty {
            throw NSError(domain: "AvenHistory", code: 1, userInfo: [NSLocalizedDescriptionKey: failure])
        }
        let legacy = (rows ?? []).compactMap(HistoryMatch.init(snapshot:))
        if let localFailure, legacy.isEmpty { throw localFailure }
        return ProfileHistory.ranked(local, legacy: legacy)
    }
}
