import Foundation

@testable import AvenCoreDesktopBridge

private typealias Navigation = DesktopSettingsNavigation
private typealias Demand = DesktopSettingsDemand

// Only synthetic identifiers, v1 frames and fixture layout indices go to the Rust peer.
private func send(_ bytes: Data?) throws {
    guard var bytes, !bytes.contains(10) else { throw CocoaError(.fileWriteUnknown) }
    bytes.append(10)
    try FileHandle.standardOutput.write(contentsOf: bytes)
}

private func event(_ window: UUID, _ session: UUID, _ revision: Int, _ action: String) -> Data? {
    let expected = "1|\(window.uuidString)|\(session.uuidString)|\(revision)|\(action)"
    guard let line = readLine(), line.utf8.elementsEqual(expected.utf8) else { return nil }
    return Data(line.utf8)
}

private func reveal(_ complete: ([String], (Int) -> Void) -> Bool) throws -> Bool {
    guard let first = readLine(), let second = readLine(), first == "Startup", second == "Tab switcher" else {
        return false
    }
    let titles = [first, second]
    var hits: [Int] = []
    guard complete(titles, { hits.append($0) }), !complete(titles, { hits.append($0) }), hits == [1] else {
        return false
    }
    try send(Data(String(hits[0]).utf8))
    return true
}

private func mac() throws -> Bool {
    let window = UUID()
    let host = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    let navigation = Navigation(window: window, host: host)
    let demand = Demand(navigation)
    func context() -> Demand.Context {
        Demand.Context(scope: navigation.snapshot.scope, host: host, features: [], focus: .settings, admitted: true)
    }
    try send(Data(window.uuidString.utf8))
    let initial = demand.open(.menu, in: context())
    guard let session = demand.session else { return false }
    try send(Data(session.uuidString.utf8))
    try send(initial)
    try send(demand.edit("no-result-fixture", session: session, revision: 1, in: context()))
    try send(demand.edit("priv", session: session, revision: 2, in: context()))
    guard let pick = event(window, session, 3, "pick:1"),
        let effects = demand.perform(pick, in: context()),
        case .revealAfterLayout(let heading) = effects.last, heading.title == "Space VPN",
        demand.canReveal(heading, in: context()),
        navigation.snapshot.pane == .section(.privacy), demand.session == nil
    else { return false }

    let reopened = demand.open(.menu, in: context())
    guard let next = demand.session, next != session, demand.perform(pick, in: context()) == nil,
        !demand.canReveal(heading, in: context())
    else { return false }
    try send(Data(next.uuidString.utf8))
    try send(reopened)
    guard let back = event(window, next, 1, "back"), demand.perform(back, in: context()) != nil else { return false }
    guard navigation.snapshot.pane == .section(.general), demand.perform(back, in: context()) == nil,
        navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true)
    else { return false }

    let opened = demand.open(.menu, in: context())
    guard let group = demand.session else { return false }
    try send(Data(group.uuidString.utf8))
    try send(opened)
    try send(demand.edit("tab switcher", session: group, revision: 1, in: context()))
    guard let enter = event(window, group, 2, "enter"),
        let selection = demand.perform(enter, in: context()),
        case .revealAfterLayout(let target) = selection.last, demand.session == nil
    else { return false }
    let shown = try reveal { titles, deliver in
        demand.completeLayout(
            target, pane: navigation.snapshot.pane, laidOutStaticTitles: titles, in: context(), deliver: deliver)
    }
    return shown && !demand.canReveal(target, in: context())
        && navigation.snapshot.pane == .section(.general)
}

private func windows() throws -> Bool {
    let window = UUID()
    let host = Navigation.Host.windows(siteTransparency: true)
    let navigation = Navigation(window: window, host: host)
    let transfer = DesktopSettingsSearchTransfer(navigation)
    try send(Data(window.uuidString.utf8))
    try send(Data(transfer.session.uuidString.utf8))
    for query in ["", "no-result-fixture", "priv"] {
        try send(transfer.refresh(query, from: navigation.snapshot.scope, current: host, features: [], admitted: true))
    }
    guard let enter = event(window, transfer.session, 3, "enter"),
        transfer.perform(enter, current: host, features: [], admitted: true) != nil,
        navigation.snapshot.pane == .section(.privacy),
        transfer.perform(enter, current: host, features: [], admitted: true) == nil
    else { return false }
    try send(transfer.refresh("", from: navigation.snapshot.scope, current: host, features: [], admitted: true))
    guard let back = event(window, transfer.session, 4, "back"),
        transfer.perform(back, current: host, features: [], admitted: true) != nil
    else {
        return false
    }
    guard navigation.snapshot.pane == .section(.general),
        transfer.perform(back, current: host, features: [], admitted: true) == nil,
        navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true)
    else { return false }
    let scope = navigation.snapshot.scope
    try send(transfer.refresh("tab switcher", from: scope, current: host, features: [], admitted: true))
    try send(transfer.refresh("tab switcher", from: scope, current: host, features: [.tabSwitcher], admitted: true))
    guard let pick = event(window, transfer.session, 6, "pick:0"),
        let selection = transfer.perform(pick, current: host, features: [.tabSwitcher], admitted: true),
        case .revealAfterLayout(let target) = selection.last, target.title == "Tab switcher"
    else { return false }
    guard navigation.snapshot.pane == .section(.general),
        transfer.canReveal(target, current: host, features: [.tabSwitcher], admitted: true),
        !transfer.canReveal(target, current: host, features: [], admitted: true)
    else { return false }
    try send(
        transfer.refresh("", from: navigation.snapshot.scope, current: host, features: [.tabSwitcher], admitted: true))
    return try reveal { titles, deliver in
        transfer.completeLayout(
            target, pane: navigation.snapshot.pane, laidOutStaticTitles: titles,
            current: host, features: [.tabSwitcher], admitted: true, deliver: deliver)
    }
}

exit((try? mac() && windows()) == true ? 0 : 1)
