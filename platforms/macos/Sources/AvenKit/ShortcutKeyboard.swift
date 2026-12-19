import AppKit
import AvenCore
import Carbon
import Combine

/// Use the same physical-to-logical mapping for the recorder, menu, and global hot key.
/// Text input always receives the original AppKit event.
package struct ShortcutLayout: Equatable {
    private let keys: [UInt16: String]
    private let codes: [String: UInt16]
    private let legacy: [String: String]

    // Hardware positions also work during login or IME transitions with no layout data.
    private static let ansi: [UInt16: String] = {
        let pairs: [(Int, String)] = [
            (kVK_ANSI_A, "a"), (kVK_ANSI_B, "b"), (kVK_ANSI_C, "c"), (kVK_ANSI_D, "d"),
            (kVK_ANSI_E, "e"), (kVK_ANSI_F, "f"), (kVK_ANSI_G, "g"), (kVK_ANSI_H, "h"),
            (kVK_ANSI_I, "i"), (kVK_ANSI_J, "j"), (kVK_ANSI_K, "k"), (kVK_ANSI_L, "l"),
            (kVK_ANSI_M, "m"), (kVK_ANSI_N, "n"), (kVK_ANSI_O, "o"), (kVK_ANSI_P, "p"),
            (kVK_ANSI_Q, "q"), (kVK_ANSI_R, "r"), (kVK_ANSI_S, "s"), (kVK_ANSI_T, "t"),
            (kVK_ANSI_U, "u"), (kVK_ANSI_V, "v"), (kVK_ANSI_W, "w"), (kVK_ANSI_X, "x"),
            (kVK_ANSI_Y, "y"), (kVK_ANSI_Z, "z"),
            (kVK_ANSI_0, "0"), (kVK_ANSI_1, "1"), (kVK_ANSI_2, "2"), (kVK_ANSI_3, "3"),
            (kVK_ANSI_4, "4"), (kVK_ANSI_5, "5"), (kVK_ANSI_6, "6"), (kVK_ANSI_7, "7"),
            (kVK_ANSI_8, "8"), (kVK_ANSI_9, "9"), (kVK_ANSI_Minus, "-"), (kVK_ANSI_Equal, "="),
            (kVK_ANSI_LeftBracket, "["), (kVK_ANSI_RightBracket, "]"), (kVK_ANSI_Backslash, "\\"),
            (kVK_ANSI_Semicolon, ";"), (kVK_ANSI_Quote, "'"), (kVK_ANSI_Comma, ","),
            (kVK_ANSI_Period, "."), (kVK_ANSI_Slash, "/"), (kVK_ANSI_Grave, "`"),
        ]
        return Dictionary(uniqueKeysWithValues: pairs.map { (UInt16($0.0), $0.1) })
    }()

    init(ascii: [UInt16: String], enabled: [[UInt16: String]] = []) {
        var keys = Self.ansi
        var codes = Dictionary(uniqueKeysWithValues: keys.map { ($1, $0) })
        // Preserve Latin layouts (including QWERTZ) without losing a shortcut when
        // the layout moves an ASCII key onto a punctuation or accent position.
        // Number shortcuts stay on the number row even if digits require Shift.
        var assigned = Set<String>()
        for code in ascii.keys.sorted() {
            guard let key = ascii[code], let original = keys[code], let oldCode = codes[key],
                key.first?.isNumber == false, original.first?.isNumber == false,
                assigned.insert(key).inserted
            else { continue }
            keys[code] = key
            keys[oldCode] = original
            codes[key] = code
            codes[original] = oldCode
        }
        let special: [String: Int] = [
            "\t": kVK_Tab, " ": kVK_Space, "\r": kVK_Return, "\u{7F}": kVK_Delete,
            "\u{F700}": kVK_UpArrow, "\u{F701}": kVK_DownArrow, "\u{F702}": kVK_LeftArrow,
            "\u{F703}": kVK_RightArrow,
        ]
        for (key, code) in special { codes[key] = UInt16(code) }
        let functionKeys = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        for (index, code) in functionKeys.enumerated() {
            if let scalar = Unicode.Scalar(0xF704 + index) { codes[String(scalar)] = UInt16(code) }
        }
        var legacy = [String: String]()
        for source in enabled {
            for code in source.keys.sorted() {
                guard let key = source[code], key.first?.isASCII == false, legacy[key] == nil else { continue }
                legacy[key] = keys[code]
            }
        }
        self.keys = keys
        self.codes = codes
        self.legacy = legacy
    }

    package func keyCode(for key: String) -> UInt32? {
        codes[legacy[key] ?? key].map(UInt32.init)
    }

    package func binding(for event: NSEvent) -> ShortcutBinding {
        let flags = event.modifierFlags
        let raw = event.charactersIgnoringModifiers ?? ""
        guard !flags.intersection([.command, .control, .option]).isEmpty, let key = keys[event.keyCode]
        else { return ShortcutBinding(raw, flags) }
        return ShortcutBinding(key, flags)
    }

    /// Resolve old non-Latin recordings in memory, leaving the user's saved settings untouched.
    package func overrides(_ saved: [String: ShortcutOverride]?) -> [String: ShortcutOverride]? {
        saved?.mapValues { value in
            guard let binding = value.binding, binding.isValid, let key = legacy[binding.key] else { return value }
            return ShortcutOverride(binding: ShortcutBinding(key, binding.flags))
        }
    }

    @MainActor
    static func characters(in source: TISInputSource) -> [UInt16: String] {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return [:] }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var result = [UInt16: String]()
        let keyboardType = UInt32(LMGetKbdType())
        for code in ansi.keys {
            var dead: UInt32 = 0
            var count = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(
                layout, code, UInt16(kUCKeyActionDisplay), 0, keyboardType,
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &count, &characters)
            if status == noErr, count == 1 {
                result[code] = String(utf16CodeUnits: characters, count: count).lowercased()
            }
        }
        return result
    }

    @MainActor
    static func system() -> Self {
        let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()
        let sources = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] ?? []
        return Self(ascii: ascii.map(characters) ?? [:], enabled: sources.map(characters))
    }
}

@MainActor
package final class ShortcutKeyboard: ObservableObject {
    package static let shared = ShortcutKeyboard()
    @Published package private(set) var layout = ShortcutLayout.system()
    private var observer: AnyCancellable?

    private init() {
        observer = NotificationCenter.default.publisher(for: NSTextInputContext.keyboardSelectionDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                let next = ShortcutLayout.system()
                if self?.layout != next { self?.layout = next }
            }
    }
}
