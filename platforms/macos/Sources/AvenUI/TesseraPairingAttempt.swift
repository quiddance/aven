#if AVEN_TESSERA && AVEN_PAIRING_PREVIEW && DEBUG
    import AvenCore
    import AvenPairingInput
    import CTessera
    import Foundation
    import SystemConfiguration

    extension TesseraProvider: ManagedPairingProvider {
        var pairingEnabled: Bool { tessera_pair_available_v1() == 1 }
        var pairingInfoSource: (@Sendable () async throws -> ManagedDeviceInfo)? {
            { try await Task.detached(priority: .userInitiated) { try Self.macInfo() }.value }
        }

        static func macInfo() throws -> ManagedDeviceInfo {
            let systemName = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? ""
            let name = !systemName.isEmpty && ManagedMembership.validDeviceName(systemName) ? systemName : "Mac"
            // The mini hardware report omits serial numbers. Only take the human-readable model family.
            let task = Process()
            let pipe = Pipe()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
            task.arguments = ["SPHardwareDataType", "-detailLevel", "mini", "-json"]
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            var model = "Mac"
            if (try? task.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                if task.terminationStatus == 0,
                    let report = try? JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]],
                    let family = report["SPHardwareDataType"]?.first?["machine_name"] as? String,
                    !family.isEmpty, family.utf8.count <= 80, ManagedMembership.validDeviceName(family)
                {
                    model = family
                }
            }
            return try ManagedDeviceInfo(name: name, model: model, platform: "macOS")
        }

        @MainActor func makePairing(_ request: PairingRequest, sharing: ManagedDeviceInfo?) throws -> any PairingAttempt
        {
            guard pairingEnabled, let sharing else { throw ManagedError.unsupported }
            let mode: UInt32
            var bytes: [UInt8] = []
            switch request {
            case .inviteComputer(let member) where member.canManageIdentity: mode = 1
            case .inviteMobile(let member) where member.canManageIdentity: mode = 2
            case .join(let invitation): mode = 3; bytes = Array(invitation.utf8)
            default: throw ManagedError.refused
            }
            let root = try Self.managedRoot()
            if mode == 3 {
                try FileManager.default.createDirectory(
                    at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            let path = root.appendingPathComponent("identity.sqlite").path
            let job = bytes.withUnsafeBufferPointer { buffer in
                tessera_pair_v2(
                    mode, path, AVEN_PAIRING_SCHEME, buffer.baseAddress, buffer.count, sharing.name, sharing.model,
                    sharing.platform)
            }
            guard let job else { throw ManagedError.unavailable }
            return TesseraPairingAttempt(job)
        }
    }

    @MainActor
    final class TesseraPairingAttempt: PairingAttempt {
        private var handle: OpaquePointer?
        private var task: Task<Void, Never>?
        private var receive: (@MainActor (PairingEvent, Duration) -> Void)?
        private struct Terminal: Decodable { let state: String }
        private struct Approval: Decodable { let id: String; let info: ManagedDeviceInfo }

        init(_ job: OpaquePointer) { handle = job }

        func start(_ receive: @escaping @MainActor (PairingEvent, Duration) -> Void) {
            guard task == nil, handle != nil else { return }
            self.receive = receive
            task = Task { [weak self] in
                while !Task.isCancelled, self?.poll() == true {
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
        }

        private func poll() -> Bool {
            guard let handle else { return false }
            var status = TesseraJobStatusV1()
            guard tessera_job_status_v1(handle, &status) == 0 else { return fail() }
            let timed = status.expiry == TESSERA_PAIRING_WINDOW.rawValue
            let remaining: Duration = timed ? .milliseconds(status.remaining_ms) : .seconds(120)
            var output = [UInt8](repeating: 0, count: 16384)
            defer {
                output.withUnsafeMutableBytes {
                    if let base = $0.baseAddress { _ = memset_s(base, $0.count, 0, $0.count) }
                }
            }
            let result = tessera_poll_v1(handle, &output, 16384)
            if result != 0 {
                if result > 0, result <= 16384,
                    (try? JSONDecoder().decode(Terminal.self, from: Data(output.prefix(Int(result)))))?.state
                        == "paired"
                {
                    receive?(.paired, remaining)
                } else if timed && status.remaining_ms == 0 {
                    receive?(.expired, .zero)
                } else {
                    return fail()
                }
                return false
            }
            var length = 0
            let kind = tessera_pair_notice_v1(handle, &output, &length)
            guard kind != 0 else { return true }
            guard (0...512).contains(length),
                let event = Self.notice(kind, Data(output.prefix(length)))
            else { return fail() }
            receive?(event, remaining)
            return self.handle != nil
        }

        static func notice(_ kind: Int32, _ data: Data) -> PairingEvent? {
            switch kind {
            case 1: return String(data: data, encoding: .utf8).map(PairingEvent.invitation)
            case 2: return .qr(data)
            case 3: return String(data: data, encoding: .utf8).map(PairingEvent.displayCode)
            case 4 where data.isEmpty: return .enterCode
            case 8 where data.isEmpty: return .invalidCode
            case 6 where data.isEmpty: return .awaitingApproval
            case 7:
                guard let value = try? JSONDecoder().decode(Approval.self, from: data),
                    (try? TesseraProvider.identifier(value.id)) != nil
                else { return nil }
                return .approve(deviceID: value.id, info: value.info)
            default: return nil
            }
        }

        func reply(_ answer: PairingReply) {
            guard let handle else { return }
            let kind: UInt32
            let value: String
            switch answer {
            case .code(let digits): kind = 4; value = digits
            case .approve(let id): kind = 7; value = id
            }
            var bytes = Array(value.utf8)
            defer {
                bytes.withUnsafeMutableBytes {
                    if let base = $0.baseAddress { _ = memset_s(base, $0.count, 0, $0.count) }
                }
            }
            if tessera_pair_reply_v1(handle, kind, &bytes, bytes.count) != 0 { _ = fail() }
        }

        private func fail() -> Bool {
            receive?(.failed, .seconds(120))
            return false
        }

        func close() {
            task?.cancel()
            task = nil
            receive = nil
            if let handle {
                self.handle = nil
                tessera_release_v1(handle)
            }
        }
    }
#endif
