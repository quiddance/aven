import AvenCore
import Foundation
import MachO

/// Only the AvenUI image containing this code is eligible. Never walk the process image list.
struct DiagnosticImage: Sendable {
    let build: UUID
    let base: UInt
    let text: Range<UInt>

    static let current = loaded()

    static func loaded() -> Self? {
        let handle = #dsohandle
        var info = Dl_info()
        guard dladdr(handle, &info) != 0, let image = info.dli_fbase, let path = info.dli_fname,
            URL(fileURLWithPath: String(cString: path)).lastPathComponent == "AvenUI.dylib"
        else { return nil }
        let header = UnsafeRawPointer(image).assumingMemoryBound(to: mach_header_64.self)
        guard header.pointee.magic == MH_MAGIC_64, header.pointee.filetype == MH_DYLIB else { return nil }
        var size: UInt = 0
        guard let code = getsectiondata(header, "__TEXT", "__text", &size) else { return nil }
        let base = UInt(bitPattern: image)
        guard UInt(bitPattern: code) > base, size > 0 else { return nil }
        let start = UInt(bitPattern: code) - base
        let commands = UnsafeRawBufferPointer(
            start: header.advanced(by: 1), count: Int(header.pointee.sizeofcmds))
        var cursor = 0
        for _ in 0..<header.pointee.ncmds {
            guard commands.count - cursor >= MemoryLayout<load_command>.size else { return nil }
            let command = commands.loadUnaligned(fromByteOffset: cursor, as: load_command.self)
            let length = Int(command.cmdsize)
            guard length >= MemoryLayout<load_command>.size, length <= commands.count - cursor else { return nil }
            if command.cmd == LC_UUID, length == MemoryLayout<uuid_command>.size {
                let id = commands.loadUnaligned(fromByteOffset: cursor, as: uuid_command.self)
                return Self(build: UUID(uuid: id.uuid), base: base, text: start..<(start + size))
            }
            cursor += length
        }
        return nil
    }

    func stack(addresses: [NSNumber]) -> DiagnosticReport.Stack? {
        var offsets = [UInt32]()
        for address in addresses {
            let offset = address.uintValue &- base
            guard text.contains(offset), let relative = UInt32(exactly: offset) else { continue }
            offsets.append(relative)
            if offsets.count == 6 { break }
        }
        return DiagnosticReport.Stack(build: build, offsets: offsets)
    }

    /// Decode only the attributed thread's linear frame chain. Ignore addresses, paths and other metadata.
    func crashStack(_ data: Data) -> DiagnosticReport.Stack? {
        typealias Object = [String: Any]
        guard data.count <= 2 * 1024 * 1024, let root = try? JSONSerialization.jsonObject(with: data) as? Object
        else { return nil }
        let tree = root["callStackTree"] as? Object ?? root
        guard let threads = tree["callStacks"] as? [Object] else { return nil }
        let attributed = threads.filter { $0["threadAttributed"] as? Bool == true }
        guard attributed.count == 1, var frames = attributed.first?["callStackRootFrames"] as? [Object]
        else { return nil }
        var offsets = [UInt32]()
        for _ in 0..<64 {
            guard frames.count == 1, let frame = frames.first else { break }
            if frame["binaryName"] as? String == "AvenUI.dylib",
                let uuid = frame["binaryUUID"] as? String, UUID(uuidString: uuid) == build,
                let offset = frame["offsetIntoBinaryTextSegment"] as? UInt32, text.contains(UInt(offset))
            {
                offsets.append(offset)
                if offsets.count == 6 { break }
            }
            frames = frame["subFrames"] as? [Object] ?? []
        }
        return DiagnosticReport.Stack(build: build, offsets: offsets)
    }
}
