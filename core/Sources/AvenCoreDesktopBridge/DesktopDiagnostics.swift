import AvenCore
import Foundation

// Scoped to the regular installed browser's existing, locked workspace owner.
// No profile, URL, error object or other arbitrary event data crosses this ABI.
enum DiagnosticsAction: Int32 {
    case start = -1, read, enable, disable, clear
}

final class DesktopDiagnostics {
    let reporter: DiagnosticReporter

    init?(directory: URL, version: String, osVersion: String, marker: String) {
        guard marker.utf8.count == 64, marker.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
            DiagnosticReport(platform: .windows, osVersion: osVersion, version: version, code: .install) != nil
        else { return nil }
        reporter = DiagnosticReporter(
            directory: directory, platform: .windows, version: version, osVersion: osVersion,
            installation: marker, deliver: nil)
    }

    func apply(_ action: DiagnosticsAction) -> String? {
        switch action {
        case .start: return nil
        case .read: break
        case .enable: reporter.setEnabled(true)
        case .disable: reporter.setEnabled(false)
        case .clear:
            if !reporter.entries.isEmpty { reporter.clearLog() }
        }
        let entries = reporter.entries.map { entry in
            [
                "id": entry.id.uuidString, "json": entry.json, "status": entry.status.rawValue,
                "date": DateFormatter.localizedString(from: entry.date, dateStyle: .short, timeStyle: .medium),
            ]
        }
        let snapshot: [String: Any] = [
            "enabled": reporter.enabled, "warning": reporter.warning ?? "", "retry": reporter.needsRevocation,
            "paused": reporter.logPaused, "entries": entries,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: snapshot) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

@c(aven_core_windows_diagnostics)
public func desktopWindowsDiagnostics(
    _ handle: UnsafeMutableRawPointer?, _ action: Int32, _ version: UnsafePointer<CChar>?,
    _ marker: UnsafePointer<CChar>?
) -> UnsafeMutablePointer<CChar>? {
    guard let handle, let action = DiagnosticsAction(rawValue: action) else { return nil }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    guard !owner.visiting else { return nil }
    if action == .start {
        guard owner.file.diagnostics == nil, let version, let marker,
            let release = String(validatingCString: version), let installation = String(validatingCString: marker)
        else { return nil }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        owner.file.diagnostics = DesktopDiagnostics(
            directory: owner.file.diagnosticsDirectory, version: release,
            osVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", marker: installation)
        return owner.file.diagnostics == nil ? nil : copyString("{}")
    }
    guard version == nil, marker == nil else { return nil }
    return owner.file.diagnostics?.apply(action).map(copyString)
}
