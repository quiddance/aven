import Foundation

package enum DiagnosticsEnvironment: String, Sendable {
    case dev, production

    package var endpoint: String { "https://aven.space/api/browser-diagnostics/v1/\(rawValue)" }
}

/// The entire wire format. No additional properties, system error descriptions or client identifiers.
package struct DiagnosticReport: Encodable, Equatable, Sendable {
    package enum Platform: String, Encodable, Sendable {
        case macOS = "macos"
        case windows, linux
    }

    package enum Code: String, Codable, CaseIterable, Sendable {
        case install
        case releaseInstall = "release_install"
        case workspaceRead = "workspace_read"
        case workspaceDecode = "workspace_decode"
        case workspaceLoadInvalid = "workspace_load_invalid"
        case workspaceWrite = "workspace_write"
        case workspaceEncode = "workspace_encode"
        case workspaceSaveInvalid = "workspace_save_invalid"
        case bridgeMismatch = "bridge_mismatch"
        case invalidLayout = "layout_nonfinite"
        case invalidTransition = "transition_nonfinite"
        case crashAbort = "crash_abort"
        case crashMemory = "crash_memory"
        case crashBus = "crash_bus"
        case crashArithmetic = "crash_arithmetic"
        case crashInstruction = "crash_instruction"
        case crashTrap = "crash_trap"
        case crashOther = "crash_other"

        package var isInstall: Bool { self == .install || self == .releaseInstall }
        package var canRepeat: Bool { self == .invalidLayout || self == .invalidTransition }

        package var isCrash: Bool {
            switch self {
            case .crashAbort, .crashMemory, .crashBus, .crashArithmetic, .crashInstruction, .crashTrap, .crashOther:
                true
            case .install, .releaseInstall, .workspaceRead, .workspaceDecode, .workspaceLoadInvalid, .workspaceWrite,
                .workspaceEncode, .workspaceSaveInvalid, .bridgeMismatch, .invalidLayout, .invalidTransition:
                false
            }
        }
    }

    /// Environment and platform are fixed by the owning journal. Delivery metadata and repeat bands
    /// do not distinguish faults. Decode this subset from existing reports to restore suppression.
    package struct Signature: Decodable, Hashable, Sendable {
        package let code: Code
        package let stack: Stack?

        package let version: String
        package let osVersion: String

        package init(code: Code, stack: Stack?, version: String, osVersion: String) {
            self.code = code
            self.stack = stack
            self.version = version
            self.osVersion = osVersion
        }
    }

    package struct Stack: Codable, Hashable, Sendable {
        package let build: UUID
        package let offsets: [UInt32]

        package init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let build = try values.decode(UUID.self, forKey: .build)
            let offsets = try values.decode([UInt32].self, forKey: .offsets)
            guard let stack = Self(build: build, offsets: offsets) else {
                throw DecodingError.dataCorruptedError(forKey: .offsets, in: values, debugDescription: "Invalid stack")
            }
            self = stack
        }

        package init?(build: UUID, offsets: [UInt32]) {
            guard (1...6).contains(offsets.count), offsets.allSatisfy({ $0 > 0 && $0 < 64 * 1024 * 1024 })
            else { return nil }
            self.build = build
            self.offsets = offsets
        }
    }

    package enum RepeatBand: String, Encodable, Sendable {
        case few = "2-9"
        case many = "10-99"
        case continuous = "100+"

        package init?(failures: Int) {
            guard failures > 1 else { return nil }
            self = failures < 10 ? .few : failures < 100 ? .many : .continuous
        }
    }

    package let stack: Stack?
    package let repeatBand: RepeatBand?
    package let platform: Platform
    package let osVersion: String
    package let version: String
    package let code: Code

    package init?(
        platform: Platform, osVersion: String, version: String, code: Code,
        stack: Stack? = nil, repeatBand: RepeatBand? = nil
    ) {
        guard !code.isInstall || stack == nil, code.canRepeat || repeatBand == nil,
            Self.validVersion(version), Self.validVersion(osVersion), osVersion.first != "0"
        else { return nil }
        self.stack = stack
        self.repeatBand = repeatBand
        self.platform = platform
        self.osVersion = osVersion
        self.version = version
        self.code = code
    }

    private static func validVersion(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3
            && parts.allSatisfy {
                (1...5).contains($0.utf8.count) && ($0.count == 1 || $0.first != "0")
                    && $0.utf8.allSatisfy { (48...57).contains($0) }
            }
    }

    package func body() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
