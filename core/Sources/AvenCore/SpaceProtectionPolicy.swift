import Foundation

package enum SpaceProtectionPolicy {
    package static func acceptsSecret(_ secret: String) -> Bool {
        let bytes = secret.utf8
        guard bytes.count <= 1024 else { return false }
        if bytes.allSatisfy({ (48...57).contains($0) }) { return (6...12).contains(bytes.count) }
        return secret.count >= 8
    }

    package static func retrySeconds(after failures: UInt32) -> UInt32 {
        guard failures >= 5 else { return 0 }
        return min(900, 30 << (min(10, failures) - 5))
    }
}
