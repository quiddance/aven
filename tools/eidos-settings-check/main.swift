import Foundation

@testable import AvenCoreDesktopBridge

private typealias Navigation = DesktopSettingsNavigation
private typealias Demand = DesktopSettingsDemand

// Only synthetic window/session identifiers and the real v1 frames go to the Rust view.
private func send(_ bytes: Data?) throws {
    guard var bytes, !bytes.contains(10) else { throw CocoaError(.fileWriteUnknown) }
    bytes.append(10)
    try FileHandle.standardOutput.write(contentsOf: bytes)
}

private func event() -> Data? {
    guard let line = readLine(), line.utf8.count <= 104 else { return nil }
    return Data(line.utf8)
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
    guard let pick = event(), demand.perform(pick, in: context()) != nil,
        navigation.snapshot.pane == .section(.privacy), demand.session == nil
    else { return false }

    let reopened = demand.open(.menu, in: context())
    guard let next = demand.session, next != session, demand.perform(pick, in: context()) == nil else { return false }
    try send(Data(next.uuidString.utf8))
    try send(reopened)
    guard let back = event(), demand.perform(back, in: context()) != nil else { return false }
    return navigation.snapshot.pane == .section(.general) && demand.perform(back, in: context()) == nil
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
    guard let enter = event(),
        transfer.perform(enter, current: host, features: [], admitted: true) != nil,
        navigation.snapshot.pane == .section(.privacy),
        transfer.perform(enter, current: host, features: [], admitted: true) == nil
    else { return false }
    try send(transfer.refresh("", from: navigation.snapshot.scope, current: host, features: [], admitted: true))
    guard let back = event(), transfer.perform(back, current: host, features: [], admitted: true) != nil else {
        return false
    }
    return navigation.snapshot.pane == .section(.general)
        && transfer.perform(back, current: host, features: [], admitted: true) == nil
}

exit((try? mac() && windows()) == true ? 0 : 1)
