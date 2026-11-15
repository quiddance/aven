#if os(iOS)
    import AvenCore
    import Darwin
    import Foundation

    struct MobileExtensionPackage: Sendable {
        enum Failure: LocalizedError {
            case unsupported, tooLarge, siteLimit, storage, runtime

            var errorDescription: String? {
                switch self {
                case .unsupported:
                    "Choose an extension folder with a manifest and matching site stylesheets. This version supports exact HTTP or HTTPS sites, with CSS files in the extension folder."
                case .tooLarge: "The extension exceeds the 2 MB import limit."
                case .siteLimit:
                    "These styles exceed the website limit of 64 stylesheets or 512 KB. Turn off other styles for this site or choose a smaller folder."
                case .storage: "Aven couldn’t save the extension change."
                case .runtime: "WebKit couldn’t apply the extension. Try again."
                }
            }
        }

        let name: String
        let version: String
        let patterns: [String]
        let files: [String: Data]
        let stylesByPattern: [String: [String]]

        private static let maximumBytes = 2 * 1024 * 1024

        static func importFolder(_ url: URL) async throws -> Self {
            try await Task.detached(priority: .userInitiated) {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                var coordinationError: NSError?
                var result: Result<Self, Error>?
                NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError)
                {
                    resolved in
                    result = Result { try Self(folder: resolved) }
                }
                if let coordinationError { throw coordinationError }
                guard let result else { throw Failure.unsupported }
                return try result.get()
            }.value
        }

        init(folder: URL) throws {
            guard folder.isFileURL else { throw Failure.unsupported }
            let directory = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard directory >= 0 else { throw Failure.unsupported }
            defer { Darwin.close(directory) }
            var remaining = Self.maximumBytes
            let manifestFile = "manifest.json"
            let data = try Self.read(manifestFile, in: directory, remaining: &remaining)
            guard let manifest = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                Set(manifest.keys).isSubset(of: [
                    "manifest_version", "name", "version", "description", "content_scripts",
                ]),
                let manifestVersion = manifest["manifest_version"] as? Int, [2, 3].contains(manifestVersion),
                let name = manifest["name"] as? String, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                name.count <= 100, !name.hasPrefix("__MSG_"),
                name.rangeOfCharacter(from: .newlines) == nil,
                !name.unicodeScalars.contains(where: { $0.properties.isBidiControl }),
                let description = manifest["description"] as? String,
                !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                !description.hasPrefix("__MSG_"),
                let version = manifest["version"] as? String, !version.isEmpty, version.count <= 40,
                let scripts = manifest["content_scripts"] as? [[String: Any]], !scripts.isEmpty, scripts.count <= 20
            else { throw Failure.unsupported }

            var patterns = Set<String>()
            var styles = Set<String>()
            var styleNamesByPattern: [String: [String]] = [:]
            var occurrences = 0
            for script in scripts {
                guard Set(script.keys).isSubset(of: ["matches", "css", "run_at"]),
                    let matches = script["matches"] as? [String], !matches.isEmpty,
                    matches.count <= 20, Set(matches).count == matches.count,
                    matches.allSatisfy(Self.exactSite),
                    let files = script["css"] as? [String], !files.isEmpty,
                    files.count <= 20, Set(files).count == files.count,
                    files.allSatisfy(Self.stylesheetName)
                else { throw Failure.unsupported }
                patterns.formUnion(matches)
                styles.formUnion(files)
                occurrences += matches.count * files.count
                guard occurrences <= 256 else { throw Failure.siteLimit }
                for site in matches {
                    let previous = styleNamesByPattern[site, default: []].count
                    guard previous + files.count <= MobileWebsiteStyleBudget.maximumSheets else {
                        throw Failure.siteLimit
                    }
                    styleNamesByPattern[site, default: []].append(contentsOf: files)
                }
            }
            guard patterns.count <= 20, styles.count <= 20,
                Set(styles.map { $0.lowercased() }).count == styles.count
            else { throw Failure.unsupported }

            var copy = [manifestFile: try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys)]
            var css: [String: String] = [:]
            for file in styles {
                let data = try Self.read(file, in: directory, remaining: &remaining)
                guard let text = String(data: data, encoding: .utf8) else { throw Failure.unsupported }
                copy[file] = data
                css[file] = text
            }
            for names in styleNamesByPattern.values {
                var budget = MobileWebsiteStyleBudget()
                for name in names {
                    guard let bytes = copy[name]?.count, budget.add(bytes: bytes) else { throw Failure.siteLimit }
                }
            }
            stylesByPattern = styleNamesByPattern.mapValues { names in names.compactMap { css[$0] } }
            self.name = name
            self.version = version
            self.patterns = patterns.sorted()
            files = copy
        }

        private static func exactSite(_ pattern: String) -> Bool {
            guard pattern.hasSuffix("/*"), pattern.utf8.count <= 270,
                let scheme = pattern.range(of: "://"),
                ["http", "https"].contains(String(pattern[..<scheme.lowerBound]))
            else { return false }
            let hostEnd = pattern.index(pattern.endIndex, offsetBy: -2)
            guard hostEnd > scheme.upperBound else { return false }
            let host = pattern[scheme.upperBound..<hostEnd]
            return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
                !$0.isEmpty && $0.utf8.count <= 63 && $0.first != "-" && $0.last != "-"
                    && $0.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
            }
        }

        private static func stylesheetName(_ value: String) -> Bool {
            value.hasSuffix(".css") && value.utf8.count <= 100 && !value.hasPrefix(".")
                && value.utf8.allSatisfy {
                    (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                        || [45, 46, 95].contains($0)
                }
        }

        private static func read(_ file: String, in directory: Int32, remaining: inout Int) throws -> Data {
            let descriptor = openat(directory, file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else { throw Failure.unsupported }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
                throw Failure.unsupported
            }
            guard info.st_size <= remaining,
                let data = try handle.read(upToCount: remaining + 1), data.count <= remaining
            else { throw Failure.tooLarge }
            remaining -= data.count
            return data
        }
    }
#endif
