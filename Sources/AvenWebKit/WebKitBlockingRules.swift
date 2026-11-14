import AvenCore
import Foundation

enum WebKitBlockingRules {
    enum Category: String, CaseIterable {
        case easylist, easyprivacy

        func enabled(in settings: ContentBlockingPreferences) -> Bool {
            self == .easylist ? settings.blockAds : settings.blockTrackers
        }

        func allowedHosts(in settings: ContentBlockingPreferences) -> [String] {
            settings.exceptions
                .filter { self == .easylist ? $0.allowAds : $0.allowTrackers }
                .compactMap { SiteBlockingException.normalizedHost($0.host) }
                .sorted()
        }
    }

    struct Rule: Encodable, Hashable {
        struct Trigger: Encodable, Hashable {
            var urlFilter: String
            var caseSensitive: Bool?
            var resourceTypes: [String]?
            var loadTypes: [String]?
            var loadContexts: [String]?
            var ifFrameURL: [String]?
            var unlessFrameURL: [String]?
            var ifTopURL: [String]?

            enum CodingKeys: String, CodingKey {
                case urlFilter = "url-filter"
                case caseSensitive = "url-filter-is-case-sensitive"
                case resourceTypes = "resource-type"
                case loadTypes = "load-type"
                case loadContexts = "load-context"
                case ifFrameURL = "if-frame-url"
                case unlessFrameURL = "unless-frame-url"
                case ifTopURL = "if-top-url"
            }
        }

        struct Action: Encodable, Hashable {
            let type: String
        }

        let trigger: Trigger
        let action: Action
    }

    struct Translation {
        let blocks: [Rule]
        let exceptions: [Rule]

        func chunks(allowing hosts: [String], chunkSize: Int = 10_000) -> [[Rule]] {
            let topNavigation = Rule(
                trigger: .init(urlFilter: ".*", resourceTypes: ["document"], loadContexts: ["top-frame"]),
                action: .init(type: "ignore-previous-rules"))
            var final = exceptions + [topNavigation]
            if !hosts.isEmpty {
                final.append(
                    Rule(
                        trigger: .init(urlFilter: ".*", ifTopURL: hosts.map(exactHost)),
                        action: .init(type: "ignore-previous-rules")))
            }
            return stride(from: 0, to: blocks.count, by: chunkSize).map { start in
                Array(blocks[start..<min(start + chunkSize, blocks.count)]) + final
            }
        }
    }

    private static let allTypes = [
        "fetch", "font", "image", "media", "other", "ping", "script", "style-sheet", "svg-document", "websocket",
    ]
    private static let types = [
        "font": "font", "image": "image", "media": "media", "ping": "ping",
        "script": "script", "stylesheet": "style-sheet", "xmlhttprequest": "fetch",
    ]
    private static let supportedPattern = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#@!%&'()+,;=[]*^|")
    private static let regexMetacharacters: Set<Character> = [".", "+", "?", "[", "]", "$", "(", ")", "{", "}", "|"]
    private static let authority = "^https?://([^/@]*@)?"
    private static let hostSuffix = "\\.?[:/]"
    private static let hostCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
    private static let isCaseSensitive = "match-case"

    static func translate(_ source: String) -> Translation {
        var blocks: [Rule] = []
        var exceptions: [Rule] = []
        var seen: Set<Rule> = []
        for line in source.split(whereSeparator: \.isNewline) {
            let converted = convert(line)
            for rule in converted where seen.insert(rule).inserted {
                if rule.action.type == "block" { blocks.append(rule) } else { exceptions.append(rule) }
            }
        }
        return Translation(blocks: blocks, exceptions: exceptions)
    }

    static func convert(_ input: Substring) -> [Rule] {
        guard !input.isEmpty, !input.hasPrefix("!"), !input.hasPrefix("["),
            !input.contains("##"), !input.contains("#@#"), !input.contains("#?#"),
            !input.contains("#$#"), !input.contains("#%#")
        else { return [] }
        let allows = input.hasPrefix("@@")
        let line = allows ? input.dropFirst(2) : input
        let fields = line.split(separator: "$", maxSplits: 1, omittingEmptySubsequences: false)
        guard let pattern = fields.first, !pattern.isEmpty else { return [] }
        let options = fields.count == 2 ? fields[1].split(separator: ",") : []
        guard let filter = urlFilter(pattern, matchesCase: options.contains(Substring(isCaseSensitive))) else {
            return []
        }
        var trigger = Rule.Trigger(urlFilter: filter.pattern, caseSensitive: filter.caseSensitive)
        var explicit: Set<String> = []
        var excluded: Set<String> = []
        var frames: Bool?
        for option in options {
            if option == isCaseSensitive { continue }
            if option == "third-party" || option == "~third-party" {
                guard trigger.loadTypes == nil else { return [] }
                trigger.loadTypes = [option.hasPrefix("~") ? "first-party" : "third-party"]
                continue
            }
            if option == "subdocument" || option == "~subdocument" {
                frames = !option.hasPrefix("~")
                continue
            }
            if option.hasPrefix("domain=") {
                guard let domains = frameDomains(option.dropFirst(7)), trigger.ifFrameURL == nil,
                    trigger.unlessFrameURL == nil
                else { return [] }
                if domains.excluded {
                    trigger.unlessFrameURL = domains.patterns
                } else {
                    trigger.ifFrameURL = domains.patterns
                }
                continue
            }
            let negative = option.hasPrefix("~")
            guard let type = types[String(negative ? option.dropFirst() : option)] else { return [] }
            if negative { excluded.insert(type) } else { explicit.insert(type) }
        }
        let action = Rule.Action(type: allows ? "ignore-previous-rules" : "block")
        // The frame URL describes the document in the frame, not the initiator of a frame navigation.
        let includeFrames = (frames ?? explicit.isEmpty) && trigger.ifFrameURL == nil && trigger.unlessFrameURL == nil
        var resources = explicit.isEmpty && frames != true ? Set(allTypes) : explicit
        if includeFrames { resources.insert("document") }
        let remaining = resources.subtracting(excluded).sorted()
        guard !remaining.isEmpty else { return [] }
        trigger.resourceTypes = remaining
        return [Rule(trigger: trigger, action: action)]
    }

    static func exactHost(_ host: String) -> String {
        authority + escaped(host) + hostSuffix
    }

    private static func frameDomains(_ values: Substring) -> (patterns: [String], excluded: Bool)? {
        let domains = values.split(separator: "|")
        guard let first = domains.first else { return nil }
        let excluded = first.hasPrefix("~")
        let patterns = domains.compactMap { value -> String? in
            guard value.hasPrefix("~") == excluded,
                let host = validatedHost(excluded ? value.dropFirst() : value)
            else { return nil }
            return authority + "([^/:@]+\\.)?" + escaped(host) + hostSuffix
        }
        guard patterns.count == domains.count else { return nil }
        return (patterns, excluded)
    }

    private static func validatedHost(_ host: Substring) -> String? {
        let value = host.lowercased()
        guard !value.isEmpty, !value.hasPrefix("."), !value.hasSuffix("."), !value.contains(".."),
            value.unicodeScalars.allSatisfy(hostCharacters.contains)
        else { return nil }
        return value
    }

    private static func urlFilter(_ source: Substring, matchesCase: Bool) -> (pattern: String, caseSensitive: Bool)? {
        guard source.count >= 4, source.count <= 512,
            source.unicodeScalars.allSatisfy(supportedPattern.contains)
        else { return nil }
        var pattern = source
        if pattern.hasPrefix("||") {
            pattern = pattern.dropFirst(2)
            let hostEnd = pattern.firstIndex(where: { "^/:?*|".contains($0) }) ?? pattern.endIndex
            var name = pattern[..<hostEnd]
            if name.hasSuffix(".") { name = name.dropLast() }
            guard let host = validatedHost(name) else { return nil }
            let suffix = pattern[hostEnd...]
            // WebKit recommends a simple authority pattern for large hostname lists.
            let base = "^[^:]+://([^/:@]+\\.)?" + escaped(host)
            if suffix == "^" { return (base + "[:/]", true) }
            if suffix.isEmpty { return nil }
            if suffix.hasPrefix("/"), let regex = convertText(suffix, allowAnchors: false) {
                return (base + "\\.?(:[0-9]+)?" + regex, matchesCase)
            }
            guard suffix.hasPrefix(":"), let path = suffix.firstIndex(of: "/"),
                let port = UInt16(suffix[suffix.index(after: suffix.startIndex)..<path]), port > 0,
                let regex = convertText(suffix[path...], allowAnchors: false)
            else { return nil }
            return (base + "\\.?:\(port)" + regex, matchesCase)
        }
        if pattern.hasPrefix("/"), pattern.hasSuffix("/"),
            !pattern.dropFirst().dropLast().contains("/")
        {
            return nil
        }
        if pattern.first == "|" {
            let value = pattern.dropFirst()
            guard value.hasPrefix("http://") || value.hasPrefix("https://"),
                let regex = convertText(value, allowAnchors: true)
            else { return nil }
            return ("^" + regex, matchesCase)
        }
        guard pattern.hasPrefix("/"), let regex = convertText(pattern, allowAnchors: true) else { return nil }
        // A path pattern must never match authority, user information, or a different scheme.
        return ("^https?://[^/]+(/.*)?" + regex, matchesCase)
    }

    private static func convertText(_ source: Substring, allowAnchors: Bool) -> String? {
        var result = ""
        for (index, character) in source.enumerated() {
            switch character {
            case "*": result += result.hasSuffix(".*") ? "" : ".*"
            case "^": result += "[^a-zA-Z0-9_.%\\-]"
            case "|":
                guard allowAnchors, index == source.count - 1 else { return nil }
                result += "$"
            default:
                if regexMetacharacters.contains(character) { result += "\\" }
                result.append(character)
            }
        }
        return result
    }

    private static func escaped(_ input: String) -> String {
        NSRegularExpression.escapedPattern(for: input)
    }
}
