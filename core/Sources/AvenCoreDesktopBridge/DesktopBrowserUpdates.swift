import AvenCore
import Foundation

public typealias DesktopBrowserUpdateSink =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int64, Double,
        UnsafePointer<CChar>?
    ) -> Void

private func isReleaseVersion(_ version: String) -> Bool {
    let parts = version.split(separator: ".", omittingEmptySubsequences: false)
    return parts.count == 3 && parts.allSatisfy { part in UInt32(part).map { String($0) } == String(part) }
}

@c(aven_core_browser_update_parse_event)
public func parseDesktopBrowserUpdateEvent(
    _ bytes: UnsafePointer<UInt8>?, _ count: Int, _ expectedVersion: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ sink: DesktopBrowserUpdateSink?
) -> Int32 {
    guard let bytes, (1...131_072).contains(count), let sink else { return WorkspaceStatus.invalid.rawValue }
    func emit(
        _ kind: Int32, version: String = "", notes: String = "", size: Int64 = 0,
        expires: Double = 0, error: String = ""
    ) {
        version.withCString { version in
            notes.withCString { notes in
                error.withCString { error in sink(context, kind, version, notes, size, expires, error) }
            }
        }
    }
    do {
        let event = try UpdaterEvent.read(Data(bytes: bytes, count: count))
        let expected = expectedVersion.map(String.init(cString:)) ?? ""
        if !expected.isEmpty {
            let staged = try event.stage(BrowserUpdateOffer(version: expected, notes: "", downloadSize: 0))
            guard staged.isAvailable(approvalPending: true, helperRunning: true, now: Date()),
                let expires = staged.expiresAt
            else { throw BrowserUpdateError("The prepared update has expired.") }
            emit(
                3, version: staged.notes.version, notes: staged.notes.markdown,
                expires: expires.timeIntervalSince1970)
        } else if let offer = try event.offer() {
            guard isReleaseVersion(offer.version),
                (1...(4 << 30)).contains(offer.downloadSize), offer.notes.utf8.count <= 16_384
            else { throw BrowserUpdateError("The updater returned an invalid release.") }
            emit(2, version: offer.version, notes: offer.notes, size: offer.downloadSize)
        } else {
            emit(1)
        }
        return WorkspaceStatus.ok.rawValue
    } catch {
        emit(0, error: error.localizedDescription)
        return WorkspaceStatus.invalid.rawValue
    }
}

public typealias DesktopReleaseSink =
    @convention(c) (UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>, UnsafePointer<CChar>?) -> Void

/// Borrowed strings are valid for one callback only. Keep code literal and let
/// the native client route only explicit HTTPS actions to the browser.
@c(aven_core_browser_update_installed)
public func desktopInstalledRelease(
    _ bytes: UnsafePointer<UInt8>?, _ count: Int, _ installedVersion: UnsafePointer<CChar>?,
    _ context: UnsafeMutableRawPointer?, _ sink: DesktopReleaseSink?
) -> Int32 {
    guard let bytes, let installedVersion, let sink, (1...BrowserUpdateReceipt.releaseLimit).contains(count),
        let release = BrowserUpdateReceipt.installedRelease(
            Data(bytes: bytes, count: count), version: String(cString: installedVersion)),
        isReleaseVersion(release.version), release.markdown.utf8.count <= 16_384, !release.markdown.utf8.contains(0),
        !release.markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return WorkspaceStatus.invalid.rawValue }

    // Bound native controls even for an unusually dense update. Reject the
    // whole receipt before publishing any part of an incomplete page.
    let layout = ReleaseNotesLayout(markdown: release.markdown)
    var rows: [(Int32, String, String?)] = []
    func append(_ kind: Int32, _ text: String) {
        guard kind != 6 else {
            rows.append((kind, text, nil))
            return
        }
        let pattern = #/\[([^\]\n]+)\]\((https:\/\/[^\s()]+)\)/#
        let matches = text.matches(of: pattern)
        let readable = matches.isEmpty ? text : text.replacing(pattern) { String($0.output.1) }
        rows.append((kind, readable, nil))
        for match in matches {
            let (_, label, target) = match.output
            guard let url = URL(string: String(target)), url.scheme == "https", url.host?.isEmpty == false,
                url.user == nil, url.password == nil
            else { continue }
            rows.append((7, String(label), url.absoluteString))
        }
    }
    append(0, layout.title)
    if let intro = layout.intro { append(1, intro) }
    for section in layout.sections {
        if let title = section.title { append(2, title) }
        for block in section.blocks {
            switch block {
            case .heading(let heading): append(3, heading)
            case .paragraph(let text): append(1, text)
            case .bullets(let items): items.forEach { append(4, $0) }
            case .callout(let text): append(5, text)
            case .code(let text): append(6, text)
            }
        }
    }
    guard rows.count <= 512 else { return WorkspaceStatus.invalid.rawValue }
    for (kind, text, url) in rows {
        text.withCString { value in
            if let url {
                url.withCString { sink(context, kind, value, $0) }
            } else {
                sink(context, kind, value, nil)
            }
        }
    }
    return WorkspaceStatus.ok.rawValue
}
