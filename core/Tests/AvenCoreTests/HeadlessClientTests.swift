import AvenCore
import Foundation
import XCTest

final class HeadlessClientTests: XCTestCase {
    func testApprovalRevalidatesTheOriginalPageAndPublishesOneTransfer() throws {
        let fixture = makeFixture()
        let client = fixture.client
        let initial = client.workspace
        var commits = [Workspace]()
        client.onCommit = { commits.append($0) }
        let transfer = TabTransfer(
            tabID: fixture.tab, destinationID: fixture.crossProfile, placement: .pins, before: nil, activate: true)

        guard case .ready(let unloaded) = transfer.decide(in: initial, isPrivate: false, hasLivePage: false) else {
            return XCTFail("An unloaded tab can move without approval")
        }
        XCTAssertNil(unloaded.applying(to: initial, replacementID: UUID(), hasLivePage: true))

        client.submit(
            TabTransfer(
                tabID: fixture.tab, destinationID: UUID(), placement: .pins, before: nil, activate: true))
        XCTAssertEqual(client.engine.pendingCount, 0)
        client.submit(transfer)
        client.engine.answerNext(false)
        XCTAssertEqual(client.workspace, initial)
        XCTAssertTrue(commits.isEmpty)

        client.submit(transfer)
        let replacementPage = UUID()
        client.setPage(replacementPage, for: fixture.tab)
        client.submit(transfer)
        XCTAssertEqual(client.engine.pendingCount, 2)
        client.engine.answerNext(true)
        XCTAssertEqual(client.workspace, initial)
        XCTAssertTrue(commits.isEmpty)
        client.engine.answerNext(true)

        XCTAssertEqual(commits, [client.workspace])
        XCTAssertEqual(client.workspace.selectedSpaceID, fixture.crossProfile)
        XCTAssertFalse(client.workspace.spaces.flatMap(\.tabs).contains { $0.id == fixture.tab })
        let selected = try XCTUnwrap(client.workspace.spaces.last?.tabs.first)
        XCTAssertEqual(selected.pinnedURL, initial.spaces[0].tabs.first?.url)
        XCTAssertEqual(client.engine.closed, [replacementPage])
        try client.workspace.validate()
    }

    func testSameProfileKeepsPageAndShutdownInvalidatesPendingApproval() throws {
        let fixture = makeFixture()
        let client = fixture.client
        let initialPage = try XCTUnwrap(client.page(for: fixture.tab))
        var commits = [Workspace]()
        client.onCommit = { commits.append($0) }
        client.submit(
            TabTransfer(
                tabID: fixture.tab, destinationID: fixture.sameProfile, placement: .tabs, before: nil, activate: true))
        XCTAssertEqual(client.workspace.selectedSpaceID, fixture.sameProfile)
        XCTAssertEqual(client.workspace.spaces[1].selectedTabID, fixture.tab)
        XCTAssertEqual(client.page(for: fixture.tab), initialPage)
        XCTAssertEqual(client.engine.pendingCount, 0)
        XCTAssertEqual(commits.count, 1)

        client.submit(
            TabTransfer(
                tabID: fixture.tab, destinationID: fixture.crossProfile, placement: nil, before: nil, activate: true))
        XCTAssertEqual(client.engine.pendingCount, 1)
        client.shutdown()
        client.engine.answerNext(true)
        XCTAssertEqual(commits.count, 1)
        XCTAssertEqual(client.workspace.selectedSpaceID, fixture.sameProfile)
        XCTAssertNil(client.page(for: fixture.tab))
        XCTAssertEqual(client.engine.closed, [initialPage])
    }

    private func makeFixture() -> (client: HeadlessBrowser, tab: UUID, sameProfile: UUID, crossProfile: UUID) {
        var workspace = Workspace()
        let tab = AvenTab(url: URL(string: "https://example.test/")!, title: "Example")
        let profile = AvenProfile(name: "Work")
        let same = AvenSpace(name: "Reference", profileID: workspace.spaces[0].profileID)
        let cross = AvenSpace(name: "Work", profileID: profile.id)
        workspace.profiles.append(profile)
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        workspace.spaces += [same, cross]
        let client = HeadlessBrowser(workspace)
        client.setPage(UUID(), for: tab.id)
        return (client, tab.id, same.id, cross.id)
    }
}

private final class HeadlessBrowser {
    private(set) var workspace: Workspace
    private let session: BrowserSession<UUID>
    let engine = DeferredUnloadEngine()
    var onCommit: ((Workspace) -> Void)?
    private var pages = [UUID: UUID]()
    init(_ workspace: Workspace) {
        self.workspace = workspace
        session = BrowserSession(workspace: workspace)
        session.observeWorkspace(in: session.primaryWindowID) { [weak self] snapshot in
            self?.workspace = snapshot
            self?.onCommit?(snapshot)
        }
    }

    func page(for tab: UUID) -> UUID? { pages[tab] }

    func setPage(_ page: UUID, for tab: UUID) {
        if pages[tab] != page { session.invalidatePage(forTab: tab) }
        pages[tab] = page
    }

    func submit(_ command: TabTransfer) {
        let tab = command.tabID
        switch session.transfer(command, in: session.primaryWindowID, page: pages[tab]) {
        case .requestUnload(let id):
            engine.requestClose { [weak self] allowed in
                guard let self else { return }
                self.apply(
                    self.session.finishTransfer(id, forTab: tab, allowed: allowed, page: self.pages[tab]), tab: tab)
            }
        case let result:
            apply(result, tab: tab)
        }
    }

    private func apply(_ result: BrowserSession<UUID>.Transfer, tab: UUID) {
        if case .committed(retirePage: true) = result, let page = pages.removeValue(forKey: tab) {
            engine.close(page)
        }
    }

    func shutdown() {
        session.shutdown()
        for page in pages.values { engine.close(page) }
        pages.removeAll()
        onCommit = nil
    }
}

private final class DeferredUnloadEngine {
    private var approvals = [(Bool) -> Void]()
    private(set) var closed = [UUID]()
    var pendingCount: Int { approvals.count }

    func requestClose(_ completion: @escaping (Bool) -> Void) { approvals.append(completion) }

    func answerNext(_ allowed: Bool) { approvals.removeFirst()(allowed) }

    func close(_ page: UUID) { closed.append(page) }
}
