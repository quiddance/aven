import LoricaPreferences

extension AvenTab {
    package var canCopyPageLink: Bool { folioID == nil && pendingWebNavigation != true }
}

typealias PageLink = LoricaPreferences.PageLink
