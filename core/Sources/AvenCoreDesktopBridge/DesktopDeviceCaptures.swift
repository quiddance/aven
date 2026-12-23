import AvenCore
import Foundation

/// Tickets belong to one live window and document. Never persist them or
/// recycle a ticket when a device disappears and the site requests it again.
struct DesktopDeviceCaptures {
    typealias Source = TabDeviceCapture<String>
    private var rows: [UUID: [UUID: (source: Source, ticket: UInt64)]] = [:]
    private var sequence: UInt64 = 0

    mutating func retire(_ window: UUID) {
        rows.removeValue(forKey: window)
    }

    mutating func update(in window: UUID, sources: [Source], emit: (Source, UInt64) -> Void) {
        let previous = rows.removeValue(forKey: window)
        for source in sources {
            let ticket: UInt64
            if let old = previous?[source.id], source.matches(old.source) {
                ticket = old.ticket
            } else {
                guard sequence < UInt64.max else { return }
                sequence += 1
                ticket = sequence
            }
            rows[window, default: [:]][source.id] = (source, ticket)
            emit(source, ticket)
        }
    }
}

public typealias DesktopDeviceCaptureQuery =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UnsafeMutablePointer<UnsafePointer<CChar>?>,
        UnsafeMutablePointer<UnsafePointer<CChar>?>
    ) -> Int32

public typealias DesktopDeviceCaptureVisitor =
    @convention(c) (
        UnsafeMutableRawPointer?, UnsafePointer<CChar>, UInt64, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, Int32
    ) -> Void

@c(aven_core_workspace_visit_device_captures)
public func visitDesktopDeviceCaptures(
    _ handle: UnsafeMutableRawPointer?, _ child: OpaquePointer?, _ context: UnsafeMutableRawPointer?,
    _ query: DesktopDeviceCaptureQuery?, _ visitor: DesktopDeviceCaptureVisitor?
) -> Int32 {
    guard let handle, let query, let visitor else { return WorkspaceStatus.invalid.rawValue }
    let owner = Unmanaged<DesktopWorkspace>.fromOpaque(handle).takeUnretainedValue()
    let window = child.flatMap(owner.regularWindow(for:))
    guard child == nil || window != nil else { return WorkspaceStatus.invalid.rawValue }
    var result = WorkspaceStatus.invalid
    owner.visitSnapshot(in: window?.id) { workspace in
        let sources: [DesktopDeviceCaptures.Source] = workspace.deviceCaptures(
            windowTabs: nil, isLocked: { !owner.spaceIsAccessible($0) }
        ) { tab in
            var document: UnsafePointer<CChar>?
            var address: UnsafePointer<CChar>?
            let flags = tab.id.uuidString.withCString { query(context, $0, &document, &address) }
            guard (1...3).contains(flags), let document, let key = String(validatingCString: document), !key.isEmpty,
                let address, let text = String(validatingCString: address), let url = URL(string: text)
            else { return nil }
            return TabDeviceCapture(
                tab: tab, page: key, documentURL: url, camera: flags & 1 != 0, microphone: flags & 2 != 0)
        }
        owner.deviceCaptures.update(in: window?.id ?? owner.primaryWindowID, sources: sources) { source, ticket in
            source.id.uuidString.withCString { id in
                source.tab.displayTitle.withCString { title in
                    (source.host ?? "").withCString { host in
                        source.devices.withCString { devices in
                            let flags: Int32 = (source.camera ? 1 : 0) | (source.microphone ? 2 : 0)
                            visitor(context, id, ticket, title, host, devices, flags)
                        }
                    }
                }
            }
        }
        result = .ok
    }
    return result.rawValue
}
