import Foundation

public enum SpaceSymbols {
    public static func accepts(_ value: String) -> Bool {
        value.count == 1 || presets.contains { $0.symbol == value }
    }

    public struct Preset: Sendable {
        public let symbol: String
        public let name: String
    }

    /// Translate saved identifiers only. Source artwork and remote icon URLs are never loaded.
    public static func imported(_ value: String?) -> String {
        guard let value, !value.isEmpty, value.utf8.count <= 512,
            !value.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) && $0.value != 0x200D
                    && !(0xE0020...0xE007F).contains($0.value)
            })
        else { return "circle.fill" }
        if value.count == 1 { return value }
        var name = value.lowercased()
        let zen = "chrome://browser/skin/zen-icons/selectable/"
        if name.hasPrefix(zen) {
            name.removeFirst(zen.count)
            guard !name.contains("/"), name.hasSuffix(".svg") else { return "circle.fill" }
            name.removeLast(4)
        }
        return importedAliases[name] ?? "circle.fill"
    }
}
