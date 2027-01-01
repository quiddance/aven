import AvenCore
import Darwin
import Foundation
import os

enum VPNHelperFailure: Error {
    case unavailable, invalidMessage, retired
}

typealias VPNHelperConfiguration = AvenCore.VPNHelperConfiguration

struct VPNAuthenticationForm: Decodable, Sendable {
    struct Field: Decodable, Sendable {
        struct Choice: Decodable, Sendable {
            let value: String
            let label: String
        }
        let name: String
        let label: String
        let secret: Bool
        let choices: [Choice]?
        let value: String?
    }
    let gateway: String
    let message: String?
    let error: String?
    let fields: [Field]
}

extension VPNAuthenticationForm {
    func loginFields(afterCredentialAttempt: Bool) -> (username: String, password: String)? {
        guard !afterCredentialAttempt,
            let username = fields.first(where: {
                !$0.secret && $0.choices == nil
                    && ["user", "username", "login", "email"].contains($0.name.lowercased())
            })?.name,
            let password = fields.first(where: { field in
                guard field.secret, ["password", "passwd", "pass"].contains(field.name.lowercased()) else {
                    return false
                }
                let label = field.label.lowercased()
                return !["otp", "one-time", "one time", "token", "code", "verification", "код", "токен", "однораз"]
                    .contains(where: label.contains)
            })?.name
        else { return nil }
        return (username, password)
    }
}

struct VPNHelperEvent: Decodable, Sendable {
    enum Kind: String, Decodable {
        case authenticate, transportReady = "transport-ready", stopped
        case openAuthenticationBrowser = "open-authentication-browser"
    }
    let kind: Kind
    let id: UInt64?
    let generation: UInt64
    let form: VPNAuthenticationForm?
    let url: String?
    let error: String?
    let addresses: [String]?

    var isValid: Bool {
        func text(_ value: String?, maximum: Int) -> Bool {
            value.map { $0.utf8.count <= maximum && !$0.utf8.contains(0) } ?? true
        }
        switch kind {
        case .authenticate:
            guard id.map({ $0 > 0 }) == true, let form, url == nil, error == nil, addresses == nil,
                VPNCredentialScope(gateway: form.gateway, vpnProtocol: "anyconnect", realm: "").isValid,
                text(form.message, maximum: 4096), text(form.error, maximum: 4096), form.fields.count <= 256,
                Set(form.fields.map(\.name)).count == form.fields.count
            else { return false }
            return form.fields.allSatisfy { field in
                !field.name.isEmpty && text(field.name, maximum: 1024) && text(field.label, maximum: 4096)
                    && text(field.value, maximum: 8192) && (!field.secret || field.value == nil)
                    && (field.choices?.count ?? 0) <= 256
                    && (field.choices?.allSatisfy { text($0.value, maximum: 8192) && text($0.label, maximum: 4096) }
                        ?? true)
            }
        case .openAuthenticationBrowser:
            guard id.map({ $0 > 0 }) == true, form == nil, error == nil, addresses == nil, let url,
                text(url, maximum: 8192), !url.contains("\\"),
                !url.unicodeScalars.contains(
                    where: CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains),
                let parts = URLComponents(string: url), parts.scheme == "https", parts.url != nil,
                parts.host?.isEmpty == false, parts.user == nil, parts.password == nil
            else { return false }
            return parts.port.map { (1...65535).contains($0) } ?? true
        case .transportReady:
            guard id == nil, form == nil, url == nil, error == nil, let addresses,
                (1...16).contains(addresses.count), Set(addresses).count == addresses.count
            else { return false }
            return addresses.allSatisfy { address in
                var ipv4 = in_addr(), ipv6 = in6_addr()
                return inet_pton(AF_INET, address, &ipv4) == 1 || inet_pton(AF_INET6, address, &ipv6) == 1
            }
        case .stopped:
            return id == nil && form == nil && url == nil && addresses == nil && text(error, maximum: 4096)
        }
    }
}

// Socket lifetime is immutable; shutdown wakes blocked I/O before deinit closes
// the descriptor, so cancellation cannot race descriptor-number reuse.
private final class VPNHelperSocket: Sendable {
    let descriptor: Int32
    private let writer = DispatchQueue(label: "com.quiddance.aven.vpn.write")

    init(_ descriptor: Int32) { self.descriptor = descriptor }
    deinit { Darwin.close(descriptor) }
    func stop() { _ = Darwin.shutdown(descriptor, SHUT_RDWR) }

    static func pair() throws -> (VPNHelperSocket, VPNHelperSocket) {
        var descriptors: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { throw VPNHelperFailure.unavailable }
        let pair = (VPNHelperSocket(descriptors[0]), VPNHelperSocket(descriptors[1]))
        for socket in [pair.0, pair.1] {
            guard fcntl(socket.descriptor, F_SETFD, FD_CLOEXEC) == 0 else { throw VPNHelperFailure.unavailable }
            var enabled: Int32 = 1
            var timeout = timeval(tv_sec: 3, tv_usec: 0)
            guard
                setsockopt(
                    socket.descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled,
                    socklen_t(MemoryLayout.size(ofValue: enabled))) == 0,
                setsockopt(
                    socket.descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))
                ) == 0
            else { throw VPNHelperFailure.unavailable }
        }
        return pair
    }

    func read(_ count: Int) throws -> Data {
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { bytes in
            var offset = 0
            while offset < count {
                let size = Darwin.recv(descriptor, bytes.baseAddress!.advanced(by: offset), count - offset, 0)
                if size < 0 && errno == EINTR { continue }
                guard size > 0 else { throw VPNHelperFailure.retired }
                offset += size
            }
        }
        return data
    }

    func frame() throws -> Data {
        let prefix = try read(4)
        let count = prefix.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard (1...65536).contains(count) else { throw VPNHelperFailure.invalidMessage }
        let data = try read(Int(count))
        guard String(data: data, encoding: .utf8) != nil else { throw VPNHelperFailure.invalidMessage }
        return data
    }

    func send(_ data: Data, transferring transferred: VPNHelperSocket? = nil) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writer.async { [self] in
                do {
                    if let transferred { try sendDescriptor(transferred.descriptor) }
                    try write(data)
                    continuation.resume()
                } catch {
                    stop()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func write(_ data: Data) throws {
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let size = Darwin.send(descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                if size < 0 && errno == EINTR { continue }
                guard size > 0 else { throw VPNHelperFailure.retired }
                offset += size
            }
        }
    }

    private func sendDescriptor(_ transferred: Int32) throws {
        // Darwin's public CMSG alignment follows cmsghdr, including its payload.
        let alignment = MemoryLayout<cmsghdr>.alignment
        func aligned(_ size: Int) -> Int { (size + alignment - 1) & ~(alignment - 1) }
        let headerSize = aligned(MemoryLayout<cmsghdr>.size)
        let size = headerSize + aligned(MemoryLayout<Int32>.size)
        try withUnsafeTemporaryAllocation(byteCount: size, alignment: alignment) { control in
            control.initializeMemory(as: UInt8.self, repeating: 0)
            let header = control.baseAddress!.assumingMemoryBound(to: cmsghdr.self)
            header.pointee = cmsghdr(
                cmsg_len: socklen_t(headerSize + MemoryLayout<Int32>.size), cmsg_level: SOL_SOCKET,
                cmsg_type: SCM_RIGHTS)
            control.baseAddress!.advanced(by: headerSize).storeBytes(of: transferred, as: Int32.self)
            var marker: UInt8 = 2
            let result = withUnsafeMutablePointer(to: &marker) { marker in
                var vector = iovec(iov_base: marker, iov_len: 1)
                return withUnsafeMutablePointer(to: &vector) { vector in
                    var message = msghdr()
                    message.msg_iov = vector
                    message.msg_iovlen = 1
                    message.msg_control = control.baseAddress!
                    message.msg_controllen = socklen_t(size)
                    var result: Int
                    repeat { result = Darwin.sendmsg(descriptor, &message, 0) } while result < 0 && errno == EINTR
                    return result
                }
            }
            guard result == 1 else { throw VPNHelperFailure.retired }
        }
    }
}

private final class VPNHelperChild: Sendable {
    private struct State {
        var pid: pid_t?
        var stopping = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }
    private let process: OSAllocatedUnfairLock<State>

    init(executable: URL, arguments: [String], control: Int32, flows: Int32) throws {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw VPNHelperFailure.unavailable }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw VPNHelperFailure.unavailable }
        defer { posix_spawnattr_destroy(&attributes) }
        // Source descriptors must not be overwritten by the fixed child slots.
        let sourceControl = fcntl(control, F_DUPFD_CLOEXEC, 10)
        guard sourceControl >= 0 else { throw VPNHelperFailure.unavailable }
        defer { Darwin.close(sourceControl) }
        let sourceFlows = fcntl(flows, F_DUPFD_CLOEXEC, 10)
        guard sourceFlows >= 0 else { throw VPNHelperFailure.unavailable }
        defer { Darwin.close(sourceFlows) }
        for (source, target) in [(sourceControl, Int32(3)), (sourceFlows, Int32(4))] {
            guard posix_spawn_file_actions_adddup2(&actions, source, target) == 0 else {
                throw VPNHelperFailure.unavailable
            }
        }
        for target: Int32 in 0...2 {
            guard posix_spawn_file_actions_addopen(&actions, target, "/dev/null", O_RDWR, 0) == 0 else {
                throw VPNHelperFailure.unavailable
            }
        }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0 else {
            throw VPNHelperFailure.unavailable
        }
        let values = ([executable.path] + arguments).map { strdup($0) }
        defer { values.forEach { free($0) } }
        guard values.allSatisfy({ $0 != nil }) else { throw VPNHelperFailure.unavailable }
        var argv = values + [nil]
        var environment: [UnsafeMutablePointer<CChar>?] = [nil]
        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable.path, &actions, &attributes, &argv, &environment)
        guard status == 0 else { throw VPNHelperFailure.unavailable }
        let process = OSAllocatedUnfairLock(initialState: State(pid: pid))
        self.process = process
        let watcher = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global(qos: .utility))
        watcher.setEventHandler {
            let waiters = process.withLock { state -> [CheckedContinuation<Void, Never>] in
                guard let current = state.pid else { return [] }
                var status: Int32 = 0
                var result: pid_t
                repeat { result = waitpid(current, &status, WNOHANG) } while result < 0 && errno == EINTR
                guard result == current || (result < 0 && errno == ECHILD) else { return [] }
                state.pid = nil
                let waiters = state.waiters
                state.waiters.removeAll()
                return waiters
            }
            waiters.forEach { $0.resume() }
            watcher.cancel()
            watcher.setEventHandler(handler: nil)
        }
        watcher.resume()
    }

    deinit { stop() }

    func stop() {
        let process = process
        let requested = process.withLock { state -> Bool in
            guard !state.stopping, let pid = state.pid else { return false }
            state.stopping = true
            _ = kill(pid, SIGTERM)
            return true
        }
        guard requested else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            process.withLock { if let pid = $0.pid { _ = kill(pid, SIGKILL) } }
        }
    }

    func waitUntilStopped() async {
        await withCheckedContinuation { continuation in
            let finished = process.withLock { state -> Bool in
                guard state.pid != nil else { return true }
                state.waiters.append(continuation)
                return false
            }
            if finished { continuation.resume() }
        }
    }
}

final class VPNHelperProcess: Sendable {
    private struct State {
        var retired = false
        var ready = false
        var pendingAuthentication: UInt64?
        var lastAuthentication: UInt64 = 0
        var pendingFlows = 0
    }
    let generation: UInt64
    let events: AsyncThrowingStream<VPNHelperEvent, Error>
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let child: VPNHelperChild
    private let control: VPNHelperSocket
    private let flows: VPNHelperSocket
    private let continuation: AsyncThrowingStream<VPNHelperEvent, Error>.Continuation

    init(
        executable: URL, arguments: [String] = [], space: UUID, generation: UInt64,
        configuration: VPNHelperConfiguration
    ) async throws {
        try Task.checkCancellation()
        guard generation > 0, configuration.isValid, executable.isFileURL, executable.path.hasPrefix("/"),
            !executable.path.utf8.contains(0), arguments.allSatisfy({ !$0.utf8.contains(0) })
        else { throw VPNHelperFailure.invalidMessage }
        self.generation = generation
        let (control, childControl) = try VPNHelperSocket.pair()
        let (flows, childFlows) = try VPNHelperSocket.pair()
        self.control = control
        self.flows = flows
        child = try VPNHelperChild(
            executable: executable, arguments: arguments, control: childControl.descriptor, flows: childFlows.descriptor
        )
        let channel = AsyncThrowingStream<VPNHelperEvent, Error>.makeStream(bufferingPolicy: .bufferingOldest(8))
        events = channel.stream
        continuation = channel.continuation
        let state = state, child = child, continuation = continuation
        continuation.onTermination = { _ in
            state.withLock {
                $0.retired = true; $0.ready = false
            }
            control.stop(); flows.stop(); child.stop()
        }
        struct Setup: Encodable {
            let version = 2
            let space: String
            let generation: UInt64
            let vpn: VPNHelperConfiguration
        }
        do {
            try await control.send(
                Self.frame(Setup(space: space.uuidString, generation: generation, vpn: configuration)))
            try Task.checkCancellation()
        } catch {
            control.stop(); flows.stop(); child.stop()
            throw error
        }
        DispatchQueue(label: "com.quiddance.aven.vpn.status").async {
            defer { control.stop(); flows.stop(); child.stop() }
            do {
                while true {
                    let event = try JSONDecoder().decode(VPNHelperEvent.self, from: control.frame())
                    guard event.generation == generation, event.isValid else { throw VPNHelperFailure.invalidMessage }
                    try state.withLock { state in
                        guard !state.retired else { throw VPNHelperFailure.retired }
                        switch event.kind {
                        case .authenticate, .openAuthenticationBrowser:
                            guard !state.ready, state.pendingAuthentication == nil, let id = event.id,
                                id > state.lastAuthentication
                            else { throw VPNHelperFailure.invalidMessage }
                            state.pendingAuthentication = id; state.lastAuthentication = id
                        case .transportReady:
                            guard !state.ready, state.pendingAuthentication == nil, let addresses = event.addresses,
                                !addresses.isEmpty, addresses.count <= 16
                            else { throw VPNHelperFailure.invalidMessage }
                            state.ready = true
                        case .stopped: state.retired = true; state.ready = false
                        }
                    }
                    guard case .enqueued = continuation.yield(event) else { throw VPNHelperFailure.invalidMessage }
                    if event.kind == .stopped { break }
                }
                continuation.finish()
            } catch {
                let alreadyRetired = state.withLock {
                    let retired = $0.retired
                    $0.retired = true; $0.ready = false
                    return retired
                }
                if alreadyRetired {
                    continuation.finish()
                } else {
                    continuation.finish(throwing: VPNHelperFailure.retired)
                }
            }
        }
    }

    deinit { stop() }

    func stop() {
        state.withLock {
            $0.retired = true; $0.ready = false
        }
        control.stop(); flows.stop(); child.stop(); continuation.finish()
    }

    // Browser route retirement must also close its native sockets, then await
    // helper exit before publishing a replacement route.
    func waitUntilStopped() async { await child.waitUntilStopped() }

    func answer(id: UInt64, accepted: Bool, values: [String: String] = [:]) async throws {
        try Task.checkCancellation()
        guard values.count <= 256,
            values.allSatisfy({
                !$0.key.isEmpty && $0.key.utf8.count <= 1024 && !$0.key.utf8.contains(0)
                    && $0.value.utf8.count <= 8192 && !$0.value.utf8.contains(0)
            })
        else {
            throw VPNHelperFailure.invalidMessage
        }
        struct Reply: Encodable { let id: UInt64; let accepted: Bool; let values: [String: String] }
        let message = try Self.frame(Reply(id: id, accepted: accepted, values: values))
        try state.withLock { state in
            guard !state.retired, state.pendingAuthentication == id else { throw VPNHelperFailure.retired }
            state.pendingAuthentication = nil
        }
        do { try await control.send(message) } catch { stop(); throw error }
    }

    // Only the data capability leaves the browser. The response frame is read by
    // the native socket adapter before handing application bytes to Chromium.
    func openFlow(operation: String, endpoint: String = "", host: String = "", aliases: Bool = false) async throws
        -> FileHandle
    {
        try Task.checkCancellation()
        guard ["tcp", "udp", "resolve"].contains(operation), endpoint.utf8.count <= 64, host.utf8.count <= 254 else {
            throw VPNHelperFailure.invalidMessage
        }
        struct Request: Encodable {
            let version = 2
            let generation: UInt64
            let operation: String
            let endpoint: String
            let host: String
            let aliases: Bool?
        }
        let message = try Self.frame(
            Request(
                generation: generation, operation: operation, endpoint: endpoint, host: host,
                aliases: aliases ? true : nil), maximum: 4096)
        try state.withLock { state in
            guard !state.retired, state.ready else { throw VPNHelperFailure.retired }
            guard state.pendingFlows < 64 else { throw VPNHelperFailure.unavailable }
            state.pendingFlows += 1
        }
        defer { state.withLock { $0.pendingFlows -= 1 } }
        let (local, remote) = try VPNHelperSocket.pair()
        do { try await flows.send(message, transferring: remote) } catch { stop(); throw error }
        try Task.checkCancellation()
        guard state.withLock({ !$0.retired && $0.ready }) else { throw VPNHelperFailure.retired }
        let duplicate = fcntl(local.descriptor, F_DUPFD_CLOEXEC, 0)
        guard duplicate >= 0 else { throw VPNHelperFailure.unavailable }
        return FileHandle(fileDescriptor: duplicate, closeOnDealloc: true)
    }

    func resolve(_ host: String) async throws -> [String] {
        try await resolve(host, includingAliases: false).addresses
    }

    func resolve(_ host: String, includingAliases: Bool) async throws -> (addresses: [String], aliases: [String]) {
        let file = try await openFlow(operation: "resolve", host: host, aliases: includingAliases)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                defer { try? file.close() }
                do {
                    func read(_ count: Int) throws -> Data {
                        var data = Data()
                        while data.count < count {
                            guard let part = try file.read(upToCount: count - data.count), !part.isEmpty else {
                                throw VPNHelperFailure.retired
                            }
                            data.append(part)
                        }
                        return data
                    }
                    let prefix = try read(4)
                    let count = prefix.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                    guard (1...4096).contains(count) else { throw VPNHelperFailure.invalidMessage }
                    struct Response: Decodable { let addresses: [String]?; let aliases: [String]?; let error: String? }
                    let response = try JSONDecoder().decode(Response.self, from: read(Int(count)))
                    guard response.error == nil, let values = response.addresses, !values.isEmpty, values.count <= 256
                    else { throw VPNHelperFailure.invalidMessage }
                    let names = response.aliases ?? []
                    continuation.resume(returning: (values, includingAliases && names.count <= 8 ? names : []))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private static func frame<T: Encodable>(_ value: T, maximum: Int = 65536) throws -> Data {
        let data = try JSONEncoder().encode(value)
        guard !data.isEmpty, data.count <= maximum else { throw VPNHelperFailure.invalidMessage }
        var size = UInt32(data.count).bigEndian
        return withUnsafeBytes(of: &size) { Data($0) } + data
    }
}
