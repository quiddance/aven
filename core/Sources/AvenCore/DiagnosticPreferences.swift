import Foundation

/// Local only. A grant is valid for all reports or none, including during migration.
package struct DiagnosticPreferences: Codable, Sendable {
    private struct LegacyChoices: Codable, Sendable {
        let installs: Bool
        let updates: Bool
        let crashes: Bool
        let errors: Bool
    }

    private let schema: Int
    private let granted: Date?
    private var preferences: LegacyChoices?
    package let installations: Set<String>?
    package var firstVersion: String?  // Older builds tracked releases instead of copies.

    package init(granted: Date?, installations: Set<String>, localOnly: Bool = false) {
        // A local recording choice must never be understood as a sharing grant.
        self.schema = localOnly ? 6 : 5
        self.granted = granted
        self.installations = installations
    }

    package func consentDate(localOnly: Bool = false, allowLegacy: Bool = true) throws -> Date? {
        if localOnly {
            guard schema == 6, preferences == nil, installations != nil else { throw CocoaError(.coderReadCorrupt) }
            return granted
        }
        guard allowLegacy || schema == 5 else { throw CocoaError(.coderReadCorrupt) }
        switch schema {
        case 3 where granted != nil:
            return granted
        case 4:
            // Never expand a partial grant when collapsing the four previous switches.
            if let choices = preferences, choices.crashes == (granted != nil) {
                return choices.installs && choices.updates && choices.crashes && choices.errors ? granted : nil
            }
        case 5 where preferences == nil && installations != nil:
            return granted
        default:
            break
        }
        throw CocoaError(.coderReadCorrupt)
    }
}
