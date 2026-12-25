import Foundation

/// Ordered references in a sealed schema 3 checkpoint. The relay sees only
/// unique ciphertext digests, never filenames or assembly order.
public struct FolioMediaManifest {
    public static let chunkSize = 4 * 1024 * 1024
    public static let maxBytes = 32 * 1024 * 1024
    public static let maxChunks = 64
    public enum Failure: Error { case invalid, tooLarge }
    public let files: [String: String]
    public let digests: [String]

    public init(files: [String: String]) throws {
        guard files.count <= Self.maxChunks else { throw Failure.tooLarge }
        var seen = Set<String>()
        var count = 0
        for list in files.values {
            guard list.utf8.count < 44 * Self.maxChunks else { throw Failure.tooLarge }
            for id in list.components(separatedBy: ".") {
                guard id.utf8.count == 43,
                    id.utf8.allSatisfy({
                        (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45
                            || $0 == 95
                    })
                else { throw Failure.invalid }
                count += 1
                guard count <= Self.maxChunks else { throw Failure.tooLarge }
                seen.insert(id)
            }
        }
        self.files = files
        digests = seen.sorted()
    }

    public static func validate(_ assets: [String: Data]) throws {
        var remaining = maxBytes
        var budget = maxChunks
        for data in assets.values {
            guard !data.isEmpty else { throw Failure.invalid }
            guard data.count <= remaining else { throw Failure.tooLarge }
            remaining -= data.count
            budget -= (data.count + chunkSize - 1) / chunkSize
            guard budget >= 0 else { throw Failure.tooLarge }
        }
    }

    public static func prepare(_ assets: [String: Data], seal: (Data) throws -> String) throws -> Self {
        try validate(assets)
        return try Self(
            files: assets.mapValues { data in
                try stride(from: data.startIndex, to: data.endIndex, by: chunkSize).map { start in
                    try seal(data.subdata(in: start..<min(start + chunkSize, data.endIndex)))
                }.joined(separator: ".")
            })
    }

    public func assemble(open: (String) throws -> Data) throws -> [String: Data] {
        var remaining = Self.maxBytes
        return try files.mapValues { list in
            var file = Data()
            for id in list.components(separatedBy: ".") {
                let bytes = try open(id)
                guard !bytes.isEmpty, bytes.count <= Self.chunkSize, bytes.count <= remaining
                else { throw Failure.invalid }
                remaining -= bytes.count
                file.append(bytes)
            }
            return file
        }
    }
}
