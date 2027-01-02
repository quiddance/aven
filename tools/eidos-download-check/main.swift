import AvenCore
import Foundation

@testable import AvenCoreDesktopBridge

private typealias Rows = DesktopDownloadRows

private func publish(_ update: Rows.Update) throws {
    var line = Data("\(update.stamp.revision) \(update.stamp.lifetime) ".utf8)
    line.append(update.bytes)
    line.append(10)
    try FileHandle.standardOutput.write(contentsOf: line)
}

private func exchange(_ host: Rows.Host) throws -> Bool {
    let workspace = Workspace()
    let space = workspace.spaces[0]
    let window = UUID()
    let profile = space.profileID
    let item = Rows.Item(
        record: DownloadRecord(
            id: "example", profile: profile, name: "Example.txt", path: "", source: "", mime: "",
            state: .running, started: Date(timeIntervalSince1970: 100)),
        generation: UUID(), fileType: "Document", windowsPercent: 25, externallyRemoved: false)
    var selected = Rows.Selection(
        scope: .init(window: window, space: space.id, profile: profile, isPrivate: false, presentation: UUID()),
        workspace: workspace, accessRevision: 1, items: [item])
    let panel = DesktopRecentDownloads(host: host, window: window) { selected }
    defer { panel.retire() }
    func open() -> Rows.Update? {
        guard let show = panel.send(.button(true))?.hover.pending, show.delayMilliseconds == 240,
            let opened = panel.send(.timer(show.token)), opened.hover.isPresented
        else { return nil }
        return opened.update
    }

    guard let first = open(), let crossing = panel.send(.button(false))?.hover.pending,
        crossing.delayMilliseconds == 180, panel.send(.popup(true))?.update == nil,
        let held = panel.send(.timer(crossing.token)), held.hover.isPresented, held.update == nil
    else { return false }
    try publish(first)
    guard let pause = readLine() else { return false }
    let expected = Rows.Target(
        scope: selected.scope, record: item.record.id, generation: item.generation, action: .pause)
    guard panel.resolve(Data(pause.utf8), from: first.stamp) == expected,
        panel.resolve(Data(pause.utf8), from: first.stamp) == nil
    else { return false }

    selected.items[0].record.paused = true
    selected.items[0].record.canResume = true
    guard let paused = panel.refresh()?.update else { return false }
    try publish(paused)
    guard let queued = readLine(), let leave = panel.send(.popup(false))?.hover.pending,
        let clear = panel.send(.timer(leave.token))?.update, clear.bytes.isEmpty,
        panel.resolve(Data(queued.utf8), from: paused.stamp) == nil
    else { return false }
    try publish(clear)
    selected.items = []
    guard let empty = open(), empty.stamp.lifetime > paused.stamp.lifetime,
        panel.resolve(Data(queued.utf8), from: paused.stamp) == nil
    else { return false }
    try publish(empty)
    selected.accessRevision += 1
    selected.scope = .init(window: window, space: space.id, profile: profile, isPrivate: true, presentation: UUID())
    guard let denied = panel.refresh(), !denied.hover.isPresented, let withdrawn = denied.update,
        withdrawn.bytes.isEmpty
    else { return false }
    try publish(withdrawn)
    guard readLine() == "dismissed" else { return false }

    var completed = item
    completed.record.state = .complete
    completed.record.path = host == .mac ? "/synthetic/Example.txt" : #"C:\synthetic\Example.txt"#
    completed.record.fileIdentity = "fixture"
    completed.record.source = "https://example.test/Example.txt"
    completed.capabilities = .init(filePresent: true, verifiedPreview: true, copyFile: true, windowsMask: 0xE3)
    selected.scope = .init(window: window, space: space.id, profile: profile, isPrivate: false, presentation: UUID())
    selected.items = [completed]
    let regular = Rows(host: host, window: window, menus: true) { selected }
    defer { regular.retire() }
    guard let frame = regular.refresh() else { return false }
    try publish(frame)
    guard let action = readLine() else { return false }
    let copy = Rows.Target(
        scope: selected.scope, record: completed.record.id, generation: completed.generation, action: .copyFile,
        menu: true)
    guard regular.resolve(Data(action.utf8), from: frame.stamp) == copy,
        regular.resolve(Data(action.utf8), from: frame.stamp) == nil
    else { return false }
    let reveal = Rows.Target(
        scope: selected.scope, record: completed.record.id, generation: completed.generation, action: .reveal)
    func check(_ update: Rows.Update?, expected: Rows.Target, resolve: (Data, Rows.Stamp) -> Rows.Target?) throws
        -> Bool
    {
        guard let update else { return false }
        try publish(update)
        guard let click = readLine() else { return false }
        return resolve(Data(click.utf8), update.stamp) == expected && resolve(Data(click.utf8), update.stamp) == nil
    }
    func compact(_ expected: Rows.Target) throws -> Bool {
        let recent = DesktopRecentDownloads(host: host, window: window) { selected }
        defer { recent.retire() }
        guard let show = recent.send(.button(true))?.hover.pending?.token else { return false }
        return try check(recent.send(.timer(show))?.update, expected: expected, resolve: recent.resolve)
    }
    if host == .windows {
        guard try check(regular.refresh(), expected: reveal, resolve: regular.resolve) else { return false }
    } else {
        guard try compact(reveal) else { return false }
    }
    selected.scope = .init(window: window, space: space.id, profile: profile, isPrivate: false, presentation: UUID())
    selected.items[0].capabilities?.windowsMask = 0
    selected.items[0].capabilities?.recentOpen = true
    selected.items[0].recentDetail = .init(now: Date(timeIntervalSince1970: 130), approvedSite: "example.test")
    guard
        try compact(
            .init(scope: selected.scope, record: completed.record.id, generation: completed.generation, action: .open))
    else { return false }

    var query = DownloadFilter()
    query.query = "Example"
    query.state = .complete
    selected.scope = .init(window: window, space: space.id, profile: profile, isPrivate: false, presentation: UUID())
    guard let index = selected.workspace.profiles.firstIndex(where: { $0.id == profile }) else { return false }
    selected.workspace.profiles[index].name = "Work"
    selected.items = [completed]
    selected.filter = .init(value: query, revision: UUID(), profiles: [profile])
    let library = Rows(host: host, window: window, menus: true) { selected }
    defer { library.retire() }
    guard let filtered = library.refresh() else { return false }
    try publish(filtered)
    guard let reset = readLine(), let result = library.resolveFilter(Data(reset.utf8), from: filtered.stamp),
        result.scope == selected.scope, result.revision == selected.filter?.revision,
        result.value == query.resetting(mediaOnly: false), result.value.query == query.query,
        library.resolveFilter(Data(reset.utf8), from: filtered.stamp) == nil
    else { return false }
    func checkFilter(_ value: DownloadFilter, expecting expected: DownloadFilter) throws -> Bool {
        selected.filter = .init(value: value, revision: UUID(), profiles: [profile])
        guard let update = library.refresh(), !update.bytes.isEmpty else { return false }
        try publish(update)
        guard let action = readLine(), let next = library.resolveFilter(Data(action.utf8), from: update.stamp)
        else { return false }
        return next.value == expected && next.revision == selected.filter?.revision
            && library.resolveFilter(Data(action.utf8), from: update.stamp) == nil
    }
    let calendar = Calendar(identifier: .gregorian)
    func sample(_ name: String, _ day: Int, _ hour: Int) throws -> Rows.Item {
        guard let started = calendar.date(from: DateComponents(year: 2024, month: 2, day: day, hour: hour))
        else { throw CocoaError(.coderInvalidValue) }
        var record = completed.record
        record.started = started
        record.id = name
        record.name = name + ".txt"
        record.path = (host == .mac ? "/synthetic/" : #"C:\synthetic\"#) + record.name
        record.fileIdentity = name
        record.source = "https://example.test/" + record.name
        return Rows.Item(
            record: record, generation: UUID(), fileType: completed.fileType, externallyRemoved: false,
            capabilities: completed.capabilities)
    }
    selected.items = try [sample("Example", 12, 14), sample("Next", 12, 12), sample("Older", 11, 12)]
    var images = result.value
    images.kind = .image
    guard try checkFilter(result.value, expecting: images) else { return false }
    selected.items = []
    guard try checkFilter(images, expecting: result.value), readLine() == "clear" else { return false }
    var complete = DownloadFilter()
    complete.state = .complete
    return try checkFilter(DownloadFilter(), expecting: complete)
}

exit((try? exchange(CommandLine.arguments.contains("--windows") ? .windows : .mac)) == true ? 0 : 1)
