import Foundation

public struct AvenToast: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let message: String
    public let symbol: String
}
