import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

// Only the owner knows which real tab a notification references. Never switch to it here.
private func exchange() throws -> Bool {
    let fixture = try ToolbarFixture()
    guard let url = URL(string: "https://example.test/background"),
        let original = fixture.owner.snapshot?.spaces.first
    else { return false }
    let tab = AvenTab(url: url, title: "Background")
    try fixture.owner.mutate { $0.spaces[0].tabs.append(tab) }
    let owner = fixture.owner
    let window = fixture.window
    var selection: DesktopToastBinding.Selection?
    let binding = DesktopToastBinding(owner: owner, window: window) { selection }

    func send(_ data: Data) throws {
        var line = data
        line.append(10)
        try FileHandle.standardOutput.write(contentsOf: line)
    }

    func show(_ toast: AvenToast) throws -> Bool {
        selection = .init(generation: UUID(), space: original.id, toast: toast)
        guard let data = binding.present(icon: toast.tabID == nil ? "\u{F06F}" : "\u{F093}") else { return false }
        try send(data)
        return true
    }

    func action() -> Data? { readLine().map { Data($0.utf8) } }

    try send(Data(window.uuidString.utf8))
    guard try show(AvenToast(message: "Link copied", symbol: "checkmark")), let dismiss = action(),
        binding.resolve(dismiss) == .dismiss, binding.resolve(dismiss) == nil
    else { return false }

    guard let afterDismissal = binding.clear() else { return false }
    try send(Data(String(afterDismissal).utf8))

    func opened() -> AvenToast {
        AvenToast(message: "Opened café", symbol: "square.on.square", tabID: tab.id)
    }

    // A delayed click and timer cannot act on the same text in a replacement.
    guard try show(opened()), let stale = action(), let first = binding.pending,
        try show(opened()), binding.expire(first) == nil, binding.resolve(stale) == nil,
        let initial = binding.pending, let token = binding.displayedToken,
        let enter = action(), binding.resolve(enter) == nil, binding.pending == nil,
        let focus = action(), binding.resolve(focus) == nil, binding.pending == nil,
        let leave = action(), binding.resolve(leave) == nil, binding.pending == nil,
        binding.expire(initial) == nil, binding.displayedToken == token,
        let blur = action(), binding.resolve(blur) == nil, let resumed = binding.pending,
        resumed.delay == .seconds(3), resumed != initial, binding.expire(initial) == nil,
        let current = action(), binding.resolve(current) == .activate(tab.id), binding.resolve(current) == nil,
        binding.expire(resumed) == nil,
        try show(opened()), let late = action(), let timer = binding.pending,
        timer.delay == .seconds(3), binding.expire(timer) == .dismiss, binding.resolve(late) == nil
    else { return false }
    guard binding.present(icon: "invalid") == nil, let clear = binding.clear() else { return false }
    try send(Data(String(clear).utf8))
    guard try show(AvenToast(message: "Link copied", symbol: "checkmark")), let fresh = action(),
        binding.resolve(dismiss) == nil, binding.resolve(fresh) == .dismiss
    else { return false }
    return owner.snapshot?.spaces.first?.selectedTabID == original.selectedTabID
}

exit((try? exchange()) == true ? 0 : 1)
