import AvenCore
import Foundation

public typealias DesktopBrowserUpdateSink =
    @convention(c) (
        UnsafeMutableRawPointer?, Int32, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Int64, Double,
        UnsafePointer<CChar>?
    ) -> Void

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
            let parts = offer.version.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3, parts.allSatisfy({ part in UInt32(part).map { String($0) } == String(part) }),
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
