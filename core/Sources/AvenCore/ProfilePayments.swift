import Foundation

/// Local consent for login and payment suggestions. Never authorizes use of a selected secret.
package enum SavedItemAccess: String, Codable, Sendable {
    case off, ask, remembered
}

/// Aven owns the choices. Device policy and the active provider can always veto use.
package struct ProfileAutofillPreferences: Equatable, Codable, Sendable {
    package private(set) var automaticSignIn = false
    package private(set) var payments: Bool?
    private var lookup: SavedItemAccess?
    package var access: SavedItemAccess { lookup ?? .ask }

    package mutating func setAccess(_ value: SavedItemAccess) { lookup = value }

    // Persist only the known switches. The engine snapshot also contains unrelated private settings.
    private static let switches = [
        "passwordSuggestions", "offerToSavePasswords", "fillAddresses", "fillPaymentMethods",
    ]
    package struct Snapshot: Equatable {
        private var values: [String: Bool] = [:]
        private var managed: [String] = []

        package init(_ input: [String: Any]) {
            let keys = ProfileAutofillPreferences.switches + ["automaticSignIn"]
            let locked = input["managedAutofillSettings"] as? [String] ?? []
            for key in keys {
                values[key] = input[key] as? Bool
                if locked.contains(key) { managed.append(key) }
            }
        }

        package var settings: [String: Any] {
            var result: [String: Any] = values
            result["managedAutofillSettings"] = managed
            return result
        }
    }

    private var values: [String: Bool]?
    private var managed: [String]?
    private var disabledOffline: [String]?

    package init() {}

    package var standalone: [String: Any] {
        var settings: [String: Any] = ["automaticSignIn": false, "managedAutofillSettings": managed ?? []]
        for key in Self.switches { settings[key] = values?[key] ?? false }
        return settings
    }

    package mutating func editOffline(_ key: String, enabled: Bool) -> Bool {
        guard Self.switches.contains(key), managed?.contains(key) != true else { return false }
        var choices = values ?? [:]
        choices[key] = enabled
        values = choices
        var pending = Set(disabledOffline ?? [])
        if enabled { pending.remove(key) } else { pending.insert(key) }
        disabledOffline = pending.sorted()
        return true
    }

    // On reconnect, a restriction wins. A background task must never turn a provider feature on.
    package mutating func observe(_ snapshot: [String: Any], explicitlyChanged: Set<String> = []) {
        let keys = Self.switches + ["automaticSignIn"]
        let locked = snapshot["managedAutofillSettings"] as? [String] ?? []
        managed = keys.filter { locked.contains($0) }
        disabledOffline = disabledOffline?.filter {
            Self.switches.contains($0) && !explicitlyChanged.contains($0) && snapshot[$0] as? Bool != false
        }
        var current = [String: Bool]()
        for key in Self.switches {
            current[key] = snapshot[key] as? Bool == true && disabledOffline?.contains(key) != true
        }
        values = current
    }

    package func restrictions(_ snapshot: [String: Any]) -> [String: Bool] {
        var changes = [String: Bool]()
        for key in Self.switches where disabledOffline?.contains(key) == true {
            let state = AutofillPreferenceState(snapshot: snapshot, key: key)
            if state.value && !state.managed { changes[key] = false }
        }
        return changes
    }

    package func applyingRestrictions(_ snapshot: [String: Any]) -> [String: Any] {
        var result = snapshot
        for key in Self.switches where disabledOffline?.contains(key) == true && snapshot[key] != nil {
            result[key] = false
        }
        return result
    }

    package static func allows(_ key: String, snapshot: [String: Any]) -> Bool {
        let state = AutofillPreferenceState(snapshot: snapshot, key: key)
        guard state.available, !state.managed else { return false }
        switch key {
        case "automaticSignIn": return true
        case "fillPaymentMethods": return state.value
        default: return false
        }
    }

    package mutating func set(_ key: String, enabled: Bool, snapshot: [String: Any]) -> Bool {
        guard Self.allows(key, snapshot: snapshot) else { return false }
        if key == "automaticSignIn" { automaticSignIn = enabled } else { payments = enabled }
        return true
    }

    package func effective(_ snapshot: [String: Any]) -> [String: Any] {
        var result = applyingRestrictions(snapshot)
        result["automaticSignIn"] = automaticSignIn && Self.allows("automaticSignIn", snapshot: snapshot)
        result["fillPaymentMethods"] = payments != false && Self.allows("fillPaymentMethods", snapshot: result)
        return result
    }
}

/// Explicitly entered local cards. No security code, PIN, track data or arbitrary extra fields.
package struct ProfilePayment: Sendable {
    let number: String
    let name: String
    let month: String
    let year: String

    package init?(_ fields: [String: String], now: Date = Date()) {
        guard Set(fields.keys) == ["cc-number", "cc-name", "cc-exp-month", "cc-exp-year"],
            let raw = fields["cc-number"], raw.utf8.count <= 40, let name = fields["cc-name"],
            name.utf8.count <= 128, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
            let month = fields["cc-exp-month"], (1...2).contains(month.utf8.count),
            let year = fields["cc-exp-year"], year.utf8.count == 4,
            (month + year).utf8.allSatisfy({ (48...57).contains($0) }),
            let m = Int(month), (1...12).contains(m), let y = Int(year)
        else { return nil }
        let number = raw.filter { $0 != " " && $0 != "-" }
        guard (12...19).contains(number.utf8.count), Set(number.utf8).count > 1 else { return nil }
        var sum = 0
        for (index, byte) in number.utf8.reversed().enumerated() {
            guard (48...57).contains(byte) else { return nil }
            let digit = Int(byte - 48) * (index.isMultiple(of: 2) ? 1 : 2)
            sum += digit > 9 ? digit - 9 : digit
        }
        let current = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: now)
        guard sum.isMultiple(of: 10), let currentYear = current.year, let currentMonth = current.month,
            y > currentYear || (y == currentYear && m >= currentMonth)
        else { return nil }
        self.number = number
        self.name = name.trimmingCharacters(in: .whitespaces)
        self.month = m < 10 ? "0" + String(m) : String(m)
        self.year = year
    }

    var label: String { "•••• " + number.suffix(4) + " · " + month + "/" + year.suffix(2) }
    package var fields: [String: String] {
        ["cc-number": number, "cc-name": name, "cc-exp-month": month, "cc-exp-year": year]
    }
}
