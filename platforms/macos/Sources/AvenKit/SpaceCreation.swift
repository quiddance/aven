import AvenCore
import Foundation

extension AvenStore {
    @discardableResult
    public func createSpace(
        name: String, symbol: String, profileID: UUID?, newProfile: AvenProfile? = nil, vpn: SpaceVPNSettings
    ) -> Bool {
        var updated = workspace
        guard
            let created = updated.createSpace(
                name: name, symbol: symbol, profileID: profileID, newProfile: newProfile, isPrivate: isPrivate)
        else { return false }
        let id = created.space
        do { try spaceVPN.prepareSpace(id, settings: vpn) } catch {
            self.error = "Could not set up the Space’s VPN: \(error.localizedDescription)"
            return false
        }
        workspace = updated
        if profileID == nil {
            engineOwner.observeProfileIfNeeded(created.profile)
        }
        selectSpace(id)
        return true
    }
}
