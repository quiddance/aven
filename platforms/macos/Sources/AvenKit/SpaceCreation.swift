import AvenCore
import Foundation

extension AvenStore {
    @discardableResult
    public func createSpace(
        name: String, symbol: String, profileID: UUID?, newProfile: AvenProfile? = nil, vpn: SpaceVPNSettings
    ) -> Bool {
        var updated = workspace
        var createdProfile: AvenProfile?
        if profileID == nil {
            createdProfile = updated.addProfile(
                name: newProfile?.name ?? name, icon: newProfile?.icon, isPrivate: isPrivate)
        }
        guard let profileID = profileID ?? createdProfile?.id,
            let id = updated.addSpace(name: name, profileID: profileID, isPrivate: isPrivate, symbol: symbol)
        else { return false }
        do { try spaceVPN.prepareSpace(id, settings: vpn) } catch {
            self.error = "Could not set up the Space’s VPN: \(error.localizedDescription)"
            return false
        }
        workspace = updated
        if let profile = createdProfile {
            engine?.observeDownloads(forProfiles: [profile.id.uuidString])
            refreshProfileSettings(profile.id)
        }
        selectSpace(id)
        return true
    }
}
