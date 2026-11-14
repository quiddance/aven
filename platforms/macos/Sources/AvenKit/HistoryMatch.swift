import AvenCore
import Foundation

public typealias HistoryMatch = AvenCore.HistoryMatch

extension AvenStore {
    public func commandBarClosedTabs(matching query: String) -> [AvenTab] {
        CommandBarResult.closedTabs(matching: query, in: workspace.archivedTabs ?? [], profileID: commandProfileID)
    }

    public func commandBarHistory(matching query: String) async throws -> [HistoryMatch] {
        try await commandBarHistory(matching: query, profileID: commandProfileID)
    }

    package func commandBarHistory(matching query: String, profileID: UUID) async throws -> [HistoryMatch] {
        guard !isPrivate, let engine else { return [] }
        let profile = profileID.uuidString
        let (rows, failure) = await withCheckedContinuation { continuation in
            engine.history(matching: query.trimmingCharacters(in: .whitespacesAndNewlines), profile: profile) {
                rows, failure in continuation.resume(returning: (rows, failure))
            }
        }
        if let failure {
            throw NSError(domain: "AvenHistory", code: 1, userInfo: [NSLocalizedDescriptionKey: failure])
        }
        return (rows ?? []).compactMap(HistoryMatch.init(snapshot:))
    }
}
