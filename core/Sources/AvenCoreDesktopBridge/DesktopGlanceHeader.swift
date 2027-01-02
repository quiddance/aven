import AvenCore
import Foundation

/// Collapsed, committed standalone Glance. Editing and transfers remain native proposals.
final class DesktopGlanceHeader {
    typealias Promotion = DesktopGlancePromotion

    /// Sample the committed document and its security together. Rotate the scope generation
    /// on admission changes, including a prompt opening and closing between callbacks.
    struct Source {
        var promotion: Promotion.Source
        var security: PageSecurity
        var canEdit: Bool
        var prompt: Bool
    }

    enum Effect: Equatable {
        case edit(glance: UUID, page: UUID)
        case promote(Promotion.Effect)
    }

    private struct Frame: Encodable {
        let version = 1
        let session: UUID
        let revision: UInt64
        let profile: String
        let canEdit: Bool
        let address: DesktopAddressBinding.Presentation
        let promotion: Promotion.Frame
    }

    private struct Opening {
        let token: UUID
        let security: PageSecurity
        let canEdit: Bool
    }

    private let promotion: Promotion
    private var active: Opening?
    var session: UUID { promotion.session }
    var revision: UInt64 { promotion.revision }

    init(scope: Promotion.Scope, macSource: UUID, glance: UUID, page: UUID) {
        promotion = Promotion(scope: scope, macSource: macSource, glance: glance, page: page)
    }

    init(scope: Promotion.Scope, owner: DesktopWorkspace, glance: UUID, page: UUID) {
        promotion = Promotion(scope: scope, owner: owner, glance: glance, page: page)
    }

    func retire() {
        active = nil
        promotion.retire()
    }

    func present(_ current: Source) -> Data? {
        let live = current.promotion
        guard !current.prompt, let display = promotion.presentation(live),
            DesktopProfilePicker.validLabel(display.profile)
        else {
            retire()
            return nil
        }
        let page = DesktopAddressBinding.Page(
            tab: live.glance, profile: live.profile, workspaceURL: live.url, visible: live.url,
            document: live.page, committed: .init(id: live.page, url: live.url, security: current.security))
        // A Glance always displays the host, regardless of the regular toolbar preference.
        guard let content = DesktopAddressBinding.content(page, full: false), content.label == live.url.host else {
            retire()
            return nil
        }
        let opening = Opening(token: UUID(), security: current.security, canEdit: current.canEdit)
        let frame = Frame(
            session: session, revision: revision, profile: display.profile, canEdit: current.canEdit,
            address: .init(window: live.scope.window, token: opening.token, label: content.label, hint: content.hint),
            promotion: display.frame)
        guard let bytes = try? JSONEncoder().encode(frame), bytes.count <= 256 * 1024 else {
            retire()
            return nil
        }
        active = opening
        return bytes
    }

    func resolve(_ bytes: Data, current: Source) -> Effect? {
        guard let active, !current.prompt, active.security == current.security, active.canEdit == current.canEdit else {
            retire()
            return nil
        }
        let live = current.promotion
        if DesktopAddressBinding.matchesEdit(bytes, window: live.scope.window, token: active.token) {
            guard promotion.isCurrent(live), active.canEdit else { return nil }
            retire()
            return .edit(glance: live.glance, page: live.page)
        }
        guard let proposal = promotion.resolve(bytes, current: live) else { return nil }
        retire()
        return .promote(proposal)
    }
}
