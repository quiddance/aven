import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

final class ToolbarFixture {
    let owner: DesktopWorkspace
    let window: UUID
    var selection: DesktopToolbarBinding.Selection
    private let directory: URL
    lazy var binding = DesktopToolbarBinding(owner: owner, window: window) { [weak self] in self?.selection }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("synthetic.json")
        var model = Workspace()
        let tab = AvenTab(url: URL(string: "https://example.test/")!)
        model.spaces[0].tabs = [tab]
        model.spaces[0].selectedTabID = tab.id
        try JSONEncoder().encode(model).write(to: file)
        owner = try DesktopWorkspace(path: file.path)
        window = owner.primaryWindowID
        let id = DesktopPageNavigation.Identity(
            window: window, tab: tab.id, profile: model.spaces[0].profileID,
            page: UUID(), document: UUID(), epoch: UUID())
        let page = DesktopAddressBinding.Page(
            tab: tab.id, profile: id.profile, workspaceURL: tab.url, visible: tab.url, document: id.document)
        selection = .init(
            generation: UUID(), nativePage: id.page,
            address: .init(window: window, isPrivate: false, epoch: id.epoch, page: page),
            navigation: .init(identity: id, back: true, forward: true, reload: .reload, admitted: true))
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    static func empty() throws -> ToolbarFixture {
        let fixture = try ToolbarFixture()
        try fixture.owner.mutate {
            $0.spaces[0].tabs = []
            $0.spaces[0].selectedTabID = nil
        }
        fixture.selection.address.page = nil
        fixture.selection.nativePage = nil
        fixture.selection.navigation = nil
        fixture.selection.generation = UUID()
        return fixture
    }

    func prepare(_ index: Int) -> DesktopToolbarBinding.Target {
        let old = selection.navigation!.identity
        let id = DesktopPageNavigation.Identity(
            window: window, tab: old.tab, profile: old.profile,
            page: old.page, document: old.document, epoch: UUID())
        selection.navigation?.identity = id
        selection.address.epoch = id.epoch
        selection.navigation?.reload = index == 3 ? .stop : .reload
        if index == 0 { return .address(.openCommandBar(edit: true, split: false)) }
        let actions: [DesktopPageNavigation.Destination] = [.historyBack, .historyForward, .stop, .reload]
        return .navigation(.init(identity: id, destination: actions[index - 1]))
    }
}
