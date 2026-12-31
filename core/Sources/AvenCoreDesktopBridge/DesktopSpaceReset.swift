import AvenCore
import Foundation

/// One inactive reset owner per regular window. Use on the workspace executor outside bridge visitors.
final class DesktopSpaceReset {
    struct Document: Equatable {
        let page: UUID
        let document: UUID
    }

    struct Context: Equatable {
        var window: UUID
        var opening: UUID
        var space: UUID
        var revision: UInt64
        var rows: UInt64
        /// Regular foreground owner, no Glance, detached/private mode or competing native action.
        var admitted: Bool
        /// Include previews and every affected window. Explicit empty lists identify sleeping pins.
        var pages: [UUID: [Document]]
    }

    enum Prompt: Equatable {
        case reset(String)
        case unload(Document)
    }

    final class Request {
        let prompt: Prompt
        fileprivate init(_ prompt: Prompt) { self.prompt = prompt }
    }

    enum Result: Equatable {
        case ignored, cancelled, awaitingUnload, committed([UUID])
    }

    private struct Attempt {
        let context: Context
        let documents: [Document]
        var preflight: ClosePreflight
        var pending: Request
    }

    private weak var owner: DesktopWorkspace?
    private let window: UUID
    private let child: UUID?
    private var attempt: Attempt?

    init(owner: DesktopWorkspace, window: UUID) {
        self.owner = owner
        self.window = window
        child = window == owner.primaryWindowID ? nil : window
    }

    private func target(in context: Context) -> AvenSpace? {
        guard context.admitted, context.window == window, let owner, !owner.visiting,
            owner.spaceAuthentication == nil, owner.spaceProfilePlans[window] == nil,
            owner.revision == context.revision, owner.commandRevisions(in: child)?.rows == context.rows,
            let snapshot = owner.rawCommandSnapshot(in: child),
            let space = snapshot.spaces.first(where: { $0.id == context.space }),
            let batch = try? DesktopSidebarBatch(resettingPinsIn: space),
            Set(batch.ids) == Set(context.pages.keys),
            (try? batch.validate(in: snapshot, destination: space.id, owner: owner)) != nil
        else { return nil }
        return space
    }

    func begin(in context: Context) -> Bool {
        guard attempt == nil, let space = target(in: context) else { return false }
        let documents = space.pinResetIDs.flatMap { context.pages[$0] ?? [] }
        guard Set(documents.map(\.page)).count == documents.count else { return false }
        attempt = Attempt(
            context: context, documents: documents,
            preflight: ClosePreflight(pageCount: documents.count), pending: Request(.reset(space.name)))
        return true
    }

    /// Revalidate before displaying each prompt as well as on its response.
    func request(in current: Context) -> Request? {
        guard owner?.visiting != true, let attempt else { return nil }
        guard current == attempt.context, target(in: current) != nil else {
            dismiss()
            return nil
        }
        return attempt.pending
    }

    func answer(_ reply: Request, allowed: Bool, in current: Context) -> Result {
        guard owner?.visiting != true, var active = attempt, active.pending === reply else { return .ignored }
        guard request(in: current) != nil, let owner else { return .cancelled }
        switch reply.prompt {
        case .reset:
            guard allowed else {
                dismiss()
                return .cancelled
            }
        case .unload:
            guard case .confirm(let index) = active.preflight.next, active.preflight.receive(allowed, at: index)
            else { return .ignored }
        }
        switch active.preflight.next {
        case .confirm(let index):
            active.pending = Request(.unload(active.documents[index]))
            attempt = active
            return .awaitingUnload
        case .finished(false):
            dismiss()
            return .cancelled
        case .finished(true):
            // Reserve only for the synchronous commit. Prompts never own a workspace plan.
            attempt = nil
            guard
                let plan = try? owner.prepareSpaceChange(
                    in: child, operation: .resetSpacePins, space: current.space, name: "", method: nil),
                let committed = try? owner.finishSpaceChange(
                    in: child, token: plan.token, authenticated: false, commit: true)
            else { return .cancelled }
            return .committed(committed.retiring)
        }
    }

    func dismiss() {
        attempt = nil
    }
}
