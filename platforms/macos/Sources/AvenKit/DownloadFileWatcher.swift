import CoreServices
import Foundation

@MainActor
final class DownloadFileWatcher {
    private let queue = DispatchQueue(label: "dev.aven.download-watcher", qos: .utility)
    private let retiring = DispatchGroup()
    private let action: @MainActor @Sendable () -> Void
    private var registration: DispatchWorkItem?
    private var subscription: Subscription?
    private var paths = Set<String>()

    init(_ action: @escaping @MainActor @Sendable () -> Void) { self.action = action }

    deinit {
        registration?.cancel()
        if let subscription {
            queue.async { subscription.stop() }
        }
    }

    func watch(_ directories: [String]) {
        let requested = Set(directories)
        guard requested != paths else { return }
        paths = requested
        registration?.cancel()
        registration = nil
        if let previous = subscription {
            queue.async { previous.stop() }
        }
        subscription = nil
        // An empty index has no file identities to reconcile.
        guard !requested.isEmpty else { return }
        let next = Subscription(queue: queue, retiring: retiring)
        subscription = next
        let start = DispatchWorkItem { [weak self] in
            next.start(requested) { [weak self, weak next] event in
                guard let self, let next, self.subscription === next else { return }
                switch event {
                case .failed:
                    self.subscription = nil
                    self.paths.removeAll()
                case .directoryLost:
                    self.watch([])
                    self.action()
                case .changed:
                    self.action()
                }
            }
        }
        registration = start
        queue.async(execute: start)
    }

    /// Removal must finish before the private volume can be unmounted.
    func finishPendingChanges() async {
        await withCheckedContinuation { continuation in
            queue.async { [queue, retiring] in
                retiring.notify(queue: queue) { continuation.resume() }
            }
        }
    }
}

// Start and stop can both wait on fseventsd. The watcher's serial utility
// queue owns the stream exclusively. Only the immutable callback crosses queues.
private final class Subscription: @unchecked Sendable {
    enum Event { case changed, directoryLost, failed }
    private let queue: DispatchQueue
    private let retiring: DispatchGroup
    private var registrationsRemaining = 0
    private var sources: [Int32: DispatchSourceFileSystemObject] = [:]

    init(queue: DispatchQueue, retiring: DispatchGroup) {
        self.queue = queue
        self.retiring = retiring
    }

    private final class Callback: Sendable {
        let action: @MainActor @Sendable (Event) -> Void
        init(_ action: @escaping @MainActor @Sendable (Event) -> Void) { self.action = action }
    }

    private var stream: FSEventStreamRef?

    func start(_ directories: Set<String>, notify: @escaping @MainActor @Sendable (Event) -> Void) {
        // Direct notifications avoid fseventsd registration and delivery delays
        // for the usual small set of download folders. Bound descriptor use.
        if directories.count <= 16, monitorDirectories(directories, notify: notify) {
            return
        }
        var paths = directories
        if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            paths.insert(downloads.path)
        }
        let box = Callback(notify)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { pointer in
                guard let pointer else { return nil }
                return UnsafeRawPointer(Unmanaged<Callback>.fromOpaque(pointer).retain().toOpaque())
            },
            release: { pointer in
                if let pointer { Unmanaged<Callback>.fromOpaque(pointer).release() }
            }, copyDescription: nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        let created = withExtendedLifetime(box) {
            FSEventStreamCreate(
                nil,
                { _, pointer, count, _, flags, _ in
                    let changes = FSEventStreamEventFlags(
                        kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemRemoved
                            | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount
                            | kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagMustScanSubDirs)
                    guard let pointer, (0..<count).contains(where: { flags[$0] & changes != 0 }) else { return }
                    let callback = Unmanaged<Callback>.fromOpaque(pointer).takeUnretainedValue()
                    DispatchQueue.main.async { callback.action(.changed) }
                }, &context, paths.sorted() as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25, flags
            )
        }
        if let created {
            FSEventStreamSetDispatchQueue(created, DispatchQueue.global(qos: .utility))
            if FSEventStreamStart(created) {
                stream = created
            } else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
            }
        }
        let started = stream != nil
        DispatchQueue.main.async { notify(started ? .changed : .failed) }
    }

    private func monitorDirectories(
        _ directories: Set<String>, notify: @escaping @MainActor @Sendable (Event) -> Void
    ) -> Bool {
        var descriptors: [Int32] = []
        for path in directories {
            let fd = open(path, O_EVTONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
            guard fd >= 0 else {
                for previous in descriptors { close(previous) }
                return false
            }
            descriptors.append(fd)
        }
        let lost: DispatchSource.FileSystemEvent = [.rename, .delete, .revoke]
        registrationsRemaining = descriptors.count
        for fd in descriptors {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: lost.union(.write), queue: queue)
            sources[fd] = source
            source.setRegistrationHandler { [weak self] in
                guard let self else { return }
                self.registrationsRemaining -= 1
                if self.registrationsRemaining == 0 {
                    // Reconcile moves that occurred before all watches were active.
                    DispatchQueue.main.async { notify(.changed) }
                }
            }
            source.setEventHandler { [weak self] in
                guard let flags = self?.sources[fd]?.data else { return }
                let event: Event = flags.isDisjoint(with: lost) ? .changed : .directoryLost
                DispatchQueue.main.async { notify(event) }
            }
            source.setCancelHandler { [retiring] in
                close(fd)
                retiring.leave()
            }
            source.resume()
        }
        return true
    }

    func stop() {
        for source in sources.values {
            retiring.enter()
            source.cancel()
        }
        sources.removeAll()
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
