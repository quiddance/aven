import AvenCore

// Keep the address and clipboard in the native adapter. Unknown input never exposes an endpoint.
@c(aven_core_debugging_phase)
public func desktopDebuggingPhase(
    _ enabled: Int32, _ allowed: Int32, _ hasEndpoint: Int32, _ elapsedMilliseconds: Int64
) -> Int32 {
    guard [enabled, allowed, hasEndpoint].allSatisfy({ $0 == 0 || $0 == 1 }), elapsedMilliseconds >= 0 else {
        return RemoteDebuggingPresentation.Phase.unavailable.rawValue
    }
    return RemoteDebuggingPresentation.Phase(
        enabled: enabled == 1, allowed: allowed == 1, hasEndpoint: hasEndpoint == 1,
        timedOut: .milliseconds(elapsedMilliseconds) >= RemoteDebuggingPresentation.timeout
    ).rawValue
}
