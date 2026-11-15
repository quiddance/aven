#if os(iOS)
    import AvenCore
    import AvenWebKit
    import Foundation
    import SwiftUI
    import WebKit

    @available(iOS 18.4, *)
    @MainActor final class MobileExtensions: ObservableObject {
        typealias Entry = MobileExtensionInstallation

        @Published private(set) var entries: [Entry] = []
        @Published private(set) var failures: Set<UUID> = []
        @Published private(set) var storageAvailable = false
        private let directory: URL
        private let writeInstallations: ([Entry]) throws -> Void
        private let refreshStyles: (UUID) -> Void
        private var droppedDuringRestore: Set<UUID> = []
        private var packages: [UUID: MobileExtensionPackage] = [:]

        init(
            directory: URL, refreshStyles: @escaping (UUID) -> Void,
            writeInstallations: @escaping ([Entry]) throws -> Void
        ) {
            self.directory = directory
            self.refreshStyles = refreshStyles
            self.writeInstallations = writeInstallations
        }

        func restore(_ records: [Entry]) async {
            for entry in records {
                do {
                    let folder = folder(for: entry.id)
                    let package = try MobileExtensionPackage(folder: folder)
                    guard package.patterns == entry.patterns, package.name == entry.name,
                        package.version == entry.version, entry.grants.isSubset(of: Set(entry.patterns))
                    else { throw MobileExtensionPackage.Failure.unsupported }
                    try await validateExtension(package, at: folder)
                    guard !droppedDuringRestore.contains(entry.profile) else { continue }
                    packages[entry.id] = package
                } catch {
                    failures.insert(entry.id)
                }
            }
            entries = records.filter { !droppedDuringRestore.contains($0.profile) }
            droppedDuringRestore.removeAll()
            storageAvailable = true
            removeOrphanedPackages()
        }

        func discardProfiles(_ ids: Set<UUID>) {
            if !storageAvailable { droppedDuringRestore.formUnion(ids) }
            for entry in entries where ids.contains(entry.profile) {
                retire(entry)
            }
            entries.removeAll { ids.contains($0.profile) }
            for profile in ids { refreshStyles(profile) }
        }

        private func removeOrphanedPackages() {
            let installed = Set(entries.map(\.id))
            guard
                let files = try? FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            else { return }
            for file in files {
                guard let id = UUID(uuidString: file.lastPathComponent), !installed.contains(id) else { continue }
                try? FileManager.default.removeItem(at: file)
            }
        }

        func styles(for url: URL, in profile: UUID) -> [String] {
            guard let pattern = WebKitWebsiteStyles.matchPattern(for: url) else { return [] }
            return assemble(entries, for: pattern, in: profile) ?? []
        }

        func install(
            _ package: MobileExtensionPackage, in profile: UUID, stillEligible: @MainActor () -> Bool
        ) async throws {
            guard storageAvailable else { throw MobileExtensionPackage.Failure.storage }
            let entry = Entry(
                id: UUID(), profile: profile, name: package.name, version: package.version, patterns: package.patterns)
            let folder = folder(for: entry.id)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for (name, data) in package.files { try data.write(to: folder.appendingPathComponent(name)) }
                try await validateExtension(package, at: folder)
                try Task.checkCancellation()
                guard stillEligible() else { throw CancellationError() }
                try save(entries + [entry])
                packages[entry.id] = package
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }

        func setEnabled(_ enabled: Bool, for id: UUID) throws {
            try update(id) { entry in entry.enabled = enabled }
        }

        func setAccess(_ allowed: Bool, to pattern: String, for id: UUID) throws {
            guard entries.first(where: { $0.id == id })?.patterns.contains(pattern) == true else { return }
            try update(id) { entry in
                if allowed { entry.grants.insert(pattern) } else { entry.grants.remove(pattern) }
            }
        }

        func remove(_ id: UUID) throws {
            guard let entry = entries.first(where: { $0.id == id }) else { return }
            try save(entries.filter { $0.id != id })
            retire(entry)
            refreshStyles(entry.profile)
        }

        private func retire(_ entry: Entry) {
            packages[entry.id] = nil
            failures.remove(entry.id)
            try? FileManager.default.removeItem(at: folder(for: entry.id))
        }

        private func update(_ id: UUID, change: (inout Entry) -> Void) throws {
            var next = entries
            guard let index = next.firstIndex(where: { $0.id == id }), !failures.contains(id) else {
                throw MobileExtensionPackage.Failure.runtime
            }
            let previouslyActive = next[index].enabled ? next[index].grants : []
            change(&next[index])
            let entry = next[index]
            if entry.enabled {
                for site in entry.grants.subtracting(previouslyActive)
                where assemble(next, for: site, in: entry.profile) == nil {
                    throw MobileExtensionPackage.Failure.siteLimit
                }
            }
            try save(next)
            refreshStyles(next[index].profile)
        }

        private func assemble(_ entries: [Entry], for site: String, in profile: UUID) -> [String]? {
            var budget = MobileWebsiteStyleBudget()
            var result: [String] = []
            for entry in entries where entry.profile == profile && entry.enabled && entry.grants.contains(site) {
                for stylesheet in packages[entry.id]?.stylesByPattern[site] ?? [] {
                    guard budget.add(bytes: stylesheet.utf8.count) else { return nil }
                    result.append(stylesheet)
                }
            }
            return result
        }

        private func validateExtension(_ package: MobileExtensionPackage, at folder: URL) async throws {
            let object = try await WKWebExtension(resourceBaseURL: folder)
            guard object.errors.isEmpty, object.hasInjectedContent, !object.hasBackgroundContent,
                object.requestedPermissions.isEmpty, object.optionalPermissions.isEmpty,
                Set(object.allRequestedMatchPatterns.map(\.string)) == Set(package.patterns)
            else { throw MobileExtensionPackage.Failure.unsupported }
        }

        private func folder(for id: UUID) -> URL {
            directory.appendingPathComponent(id.uuidString, isDirectory: true)
        }

        private func save(_ next: [Entry]) throws {
            guard storageAvailable else { throw MobileExtensionPackage.Failure.storage }
            do {
                try writeInstallations(next)
            } catch {
                throw MobileExtensionPackage.Failure.storage
            }
            entries = next
        }
    }
#endif
