import Foundation
import CoreServices

@MainActor
final class DownloadFileWatcher {
    private final class Callback { let action: () -> Void; init(_ action: @escaping () -> Void) { self.action = action } }
    private var stream: FSEventStreamRef?
    private var paths: [String] = []
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    deinit { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }
    func watch(_ directories: [String]) {
        let directories = Array(Set(directories + [FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path].compactMap { $0 })).sorted()
        guard paths != directories else { return }
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
        stream = nil; paths = directories
        let box = Callback(action)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passRetained(box).toOpaque(), retain: nil, release: { pointer in
            if let pointer { Unmanaged<Callback>.fromOpaque(pointer).release() }
        }, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, pointer, count, _, flags, _ in
            let changes = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemRemoved | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagMustScanSubDirs)
            guard let pointer, (0..<count).contains(where: { flags[$0] & changes != 0 }) else { return }
            let action = Unmanaged<Callback>.fromOpaque(pointer).takeUnretainedValue().action
            DispatchQueue.main.async(execute: action)
        }, &context, directories as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25, FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot))
        if let stream { FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility)); FSEventStreamStart(stream) }
        else { Unmanaged.passUnretained(box).release() }
    }
}
