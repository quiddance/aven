import Foundation

extension Workspace {
    /// Keep both additions local until the Space accepts the profile and icon.
    package mutating func createSpace(
        name: String, symbol: String, profileID: UUID?, newProfile: AvenProfile?, isPrivate: Bool
    ) -> (space: UUID, profile: UUID)? {
        guard profileID == nil || newProfile == nil else { return nil }
        var draft = self
        let profile =
            profileID
            ?? draft.addProfile(
                name: newProfile?.name ?? name, icon: newProfile?.icon, isPrivate: isPrivate)?.id
        guard let profile,
            let space = draft.addSpace(name: name, profileID: profile, isPrivate: isPrivate, symbol: symbol)
        else { return nil }
        self = draft
        return (space, profile)
    }
}
