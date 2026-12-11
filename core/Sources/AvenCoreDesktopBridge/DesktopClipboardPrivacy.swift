import AvenCore
import Foundation

// Zero means session-only; invalid/unclassified content stays temporary.
@c(aven_core_clipboard_temporary_lifetime)
public func desktopClipboardTemporaryLifetime(_ text: UnsafePointer<CChar>?, _ byteCount: UInt64) -> Double {
    guard byteCount <= 262_144, let text,
        let value = String(bytes: UnsafeRawBufferPointer(start: text, count: Int(byteCount)), encoding: .utf8)
    else {
        return ClipboardPrivacy.temporaryLifetime
    }
    return ClipboardPrivacy.looksPersonal(value) ? ClipboardPrivacy.temporaryLifetime : 0
}
