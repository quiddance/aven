import Foundation

package struct MobileExtensionInstallation: Codable, Equatable, Identifiable, Sendable {
    package let id: UUID
    package let profile: UUID
    package let name: String
    package let version: String
    package let patterns: [String]
    package var enabled = false
    package var grants: Set<String> = []

    package init(id: UUID = UUID(), profile: UUID, name: String, version: String, patterns: [String]) {
        self.id = id
        self.profile = profile
        self.name = name
        self.version = version
        self.patterns = patterns
    }
}

package struct MobileWebsiteStyleBudget {
    package static let maximumSheets = 64
    package static let maximumBytes = 512 * 1024
    private var remainingSheets = Self.maximumSheets
    private var remainingBytes = Self.maximumBytes

    package init() {}

    package mutating func add(bytes: Int) -> Bool {
        guard bytes >= 0, remainingSheets > 0, bytes <= remainingBytes else { return false }
        remainingSheets -= 1
        remainingBytes -= bytes
        return true
    }
}
