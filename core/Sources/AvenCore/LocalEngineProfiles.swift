import Foundation

/// Device-local identities, separate from the portable AvenProfile and workspace exports.
package struct LocalEngineProfiles: Codable, Equatable {
    private struct Replica: Codable, Equatable {
        var stores: [BrowserEngine: UUID]
        var retiring: BrowserEngine?
        var rules = StreamingRules()
        var autofill: ProfileAutofillPreferences?
        var journals: [String: CookieJournal]?

        init(_ profile: UUID) { stores = [.chromium: profile] }

        // The original development sidecar implicitly used the profile UUID for Chromium.
        private enum Legacy: String, CodingKey { case webKit, removing }
        private enum CodingKeys: String, CodingKey { case stores, retiring, rules, journals, autofill }
        init(from decoder: Decoder) throws {
            let data = try decoder.container(keyedBy: CodingKeys.self)
            rules = try data.decode(StreamingRules.self, forKey: .rules)
            autofill = try data.decodeIfPresent(ProfileAutofillPreferences.self, forKey: .autofill)
            journals = try data.decodeIfPresent([String: CookieJournal].self, forKey: .journals)
            if data.contains(.stores) {
                stores = try data.decode([BrowserEngine: UUID].self, forKey: .stores)
                retiring = try data.decodeIfPresent(BrowserEngine.self, forKey: .retiring)
            } else {
                let old = try decoder.container(keyedBy: Legacy.self)
                stores = [:]
                stores[.webKit] = try old.decodeIfPresent(UUID.self, forKey: .webKit)
                if try old.decodeIfPresent(Bool.self, forKey: .removing) == true { retiring = .webKit }
            }
        }
    }

    private var replicas: [UUID: Replica] = [:]
    private enum CodingKeys: String, CodingKey { case replicas }

    package init() {}
    package init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        replicas = try data.decode([UUID: Replica].self, forKey: .replicas)
        for id in replicas.keys where replicas[id]?.stores[.chromium] == nil {
            replicas[id]?.stores[.chromium] = id
        }
    }

    package func autofill(_ profile: UUID) -> ProfileAutofillPreferences {
        replicas[profile]?.autofill ?? ProfileAutofillPreferences()
    }

    package mutating func setAutofill(_ settings: ProfileAutofillPreferences, for profile: UUID) {
        replicas[profile, default: Replica(profile)].autofill = settings
    }

    package func rules(_ profile: UUID) -> StreamingRules { replicas[profile]?.rules ?? StreamingRules() }
    package mutating func setRules(_ rules: StreamingRules, for profile: UUID) {
        replicas[profile, default: Replica(profile)].rules = rules
    }

    package func stores(_ profile: UUID) -> [BrowserEngine: UUID] {
        replicas[profile]?.stores ?? [.chromium: profile]
    }

    package mutating func prepare(_ profile: UUID, engine: BrowserEngine) -> UUID {
        if let id = stores(profile)[engine] { return id }
        let id = UUID()
        replicas[profile, default: Replica(profile)].stores[engine] = id
        return id
    }

    package func removing(_ profile: UUID) -> Bool { replicas[profile]?.retiring != nil }

    package func removalTarget(_ profile: UUID) -> BrowserEngine? { replicas[profile]?.retiring }

    @discardableResult
    package mutating func beginRemoval(_ profile: UUID, engine: BrowserEngine) -> Bool {
        guard engine != .chromium, replicas[profile]?.stores[engine] != nil else { return false }
        if let pending = removalTarget(profile) { return pending == engine }
        replicas[profile]?.retiring = engine
        if stores(profile).count <= 2 {
            replicas[profile]?.journals = nil
        } else {
            for host in journals(profile).keys {
                replicas[profile]?.journals?[host]?.detach(engine)
            }
        }
        return true
    }

    package mutating func finishRemoval(_ profile: UUID, engine: BrowserEngine) {
        guard replicas[profile]?.retiring == engine else { return }
        replicas[profile]?.stores[engine] = nil
        replicas[profile]?.retiring = nil
    }

    package func journals(_ profile: UUID) -> [String: CookieJournal] { replicas[profile]?.journals ?? [:] }

    package mutating func record(_ journal: CookieJournal, profile: UUID, host: String) -> Bool {
        var entries = journals(profile)
        guard journal.valid, !removing(profile), let stores = replicas[profile]?.stores, stores.count >= 2,
            journal.engines.isSubset(of: stores.keys), ProfileSite.parse(host) == host,
            entries[host] != nil || entries.count < 100
        else { return false }
        entries[host] = journal
        replicas[profile]?.journals = entries
        return true
    }

    package mutating func forget(_ profile: UUID) { replicas[profile] = nil }

    package static func read(_ url: URL) throws -> Self {
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
            (attributes[.size] as? NSNumber)?.intValue ?? Int.max <= 4 * 1024 * 1024
        else { throw CocoaError(.fileReadCorruptFile) }
        let data = try Data(contentsOf: url)
        let value = try JSONDecoder().decode(Self.self, from: data)
        let identifiers = value.replicas.values.flatMap { $0.stores.values }
        guard Set(identifiers).count == identifiers.count,
            !identifiers.contains(UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))),
            value.replicas.allSatisfy({ id, entry in
                entry.stores[.chromium] == id
                    && (entry.retiring == nil
                        || (entry.retiring != .chromium && entry.retiring.flatMap { entry.stores[$0] } != nil))
                    && (entry.journals?.count ?? 0) <= 100
                    && (entry.journals ?? [:]).allSatisfy { host, journal in
                        entry.stores.count >= 2 && ProfileSite.parse(host) == host && journal.valid
                            && journal.engines.isSubset(of: entry.stores.keys)
                            && entry.retiring.map { !journal.engines.contains($0) } != false
                    }
                    && entry.rules.automatic.count <= 100
                    && entry.rules.automatic.allSatisfy { ProfileSite.parse($0) == $0 }
            })
        else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }

    package func write(_ url: URL) throws {
        let data = try JSONEncoder().encode(self)
        guard data.count <= 4 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(Windows)
            try data.write(to: url, options: .atomic)
        #else
            // No throwing step after publishing a permission change. The temporary file is private from creation.
            let staged = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString)
            let descriptor = open(staged.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            do {
                try handle.write(contentsOf: data)
                try handle.close()
                guard rename(staged.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
            } catch {
                try? FileManager.default.removeItem(at: staged)
                throw error
            }
        #endif
    }
}

/// The exact HTTPS host is the local sharing boundary for every adapter.
package enum ProfileSite {
    package static func host(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
            url.port == nil || url.port == 443, let host = url.host()?.lowercased(),
            isDNSName(host), WebsiteProfile.allowsAssignment(for: host)
        else { return nil }
        return host
    }

    /// Syntax only. Callers retain responsibility for scheme, credentials and permission.
    package static func isDNSName(_ host: String) -> Bool {
        guard host.utf8.count <= 253 else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return labels.count > 1 && labels.last?.contains(where: { $0.isLetter }) == true
            && labels.allSatisfy { label in
                (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }
    }

    package static func parse(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(where: { $0.isWhitespace || "\\%@?#".contains($0) }),
            let url = URL(string: text.contains("://") ? text : "https://" + text),
            url.path.isEmpty || url.path == "/"
        else { return nil }
        return host(url)
    }
}
