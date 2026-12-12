import AvenCore
import Foundation

@c(aven_core_space_secret_is_valid)
public func desktopSpaceSecretIsValid(_ text: UnsafePointer<CChar>?, _ byteCount: UInt64) -> Int32 {
    guard byteCount <= 1024, let text,
        let value = String(bytes: UnsafeRawBufferPointer(start: text, count: Int(byteCount)), encoding: .utf8)
    else { return 0 }
    return SpaceProtectionPolicy.acceptsSecret(value) ? 1 : 0
}

@c(aven_core_space_retry_seconds)
public func desktopSpaceRetrySeconds(_ failures: UInt32) -> UInt32 {
    SpaceProtectionPolicy.retrySeconds(after: failures)
}
