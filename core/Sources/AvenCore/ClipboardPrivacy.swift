import Foundation

public enum ClipboardPrivacy {
    public static let temporaryLifetime: TimeInterval = 120

    public static func looksPersonal(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let text = String(text.prefix(262_144))
        let patterns = [
            #"(?i)\b(password|passwd|passcode|secret|api[_ -]?key|access[_ -]?token|authorization|otp|verification code|passport|social security|date of birth)\b\s*[:=]"#,
            #"(?i)\bBearer\s+\S+|-----BEGIN [A-Z ]*PRIVATE KEY-----|\botpauth://"#,
            #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#,
            #"\b\d{3}-\d{2}-\d{4}\b"#,
            #"(?i)\b[A-Z]{2}\d{2}(?:[ ]?[A-Z0-9]){11,30}\b"#,
            #"^\s*\d{4,8}\s*$"#,
        ]
        if patterns.contains(where: { text.range(of: $0, options: .regularExpression) != nil }) { return true }
        #if canImport(Darwin)
            if let detector = try? NSDataDetector(
                types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue
                    | NSTextCheckingResult.CheckingType.address.rawValue),
                detector.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
            {
                return true
            }
        #else
            if hasPortableContact(text) { return true }
        #endif
        if let expression = try? NSRegularExpression(pattern: #"(?<!\d)(?:\d[ -]?){12,18}\d(?!\d)"#) {
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let range = Range(match.range, in: text) else { continue }
                let digits = text[range].compactMap(\.wholeNumberValue)
                guard Set(digits).count > 1 else { continue }
                let total = digits.reversed().enumerated().reduce(0) { sum, item in
                    let value = item.element * (item.offset.isMultiple(of: 2) ? 1 : 2)
                    return sum + (value > 9 ? value - 9 : value)
                }
                if total.isMultiple(of: 10) { return true }
            }
        }
        // Password-like standalone strings are conservatively short-lived too.
        if (8...128).contains(text.count), !text.contains(where: \.isWhitespace),
            !text.contains("://"), !text.hasPrefix("/"), !text.contains("@")
        {
            let classes = [
                text.contains(where: \.isUppercase), text.contains(where: \.isLowercase),
                text.contains(where: \.isNumber), text.contains { !$0.isLetter && !$0.isNumber },
            ]
            if classes.filter({ $0 }).count >= 3 { return true }
        }
        return false
    }

    static func hasPortableContact(_ text: String) -> Bool {
        let patterns = [
            #"(?<![\p{L}\d])\+?\d[\d ()-]{5,}\d(?![\p{L}\d])"#,
            #"(?i)\b\d{1,6}\s+[\p{L}\d .'-]{2,80}\s+(street|st|road|rd|avenue|ave|lane|ln|drive|dr|boulevard|blvd|way|court|ct)\b"#,
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }
}
