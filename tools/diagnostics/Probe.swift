import AvenCore
import Foundation

/// Compiled only by verify.sh into a disposable AvenUI.dylib. No browser profile or MetricKit subscription.
@MainActor
private struct RelayProbe {
    let origin: String
    let root: URL

    func run() async throws {
        func reporter(_ version: String) -> BrowserDiagnostics {
            BrowserDiagnostics(root: root, environment: .dev, version: version, osVersion: "15.2.0") { url, body in
                precondition(url.absoluteString == DiagnosticsEnvironment.dev.endpoint)
                return await DiagnosticTransport.send(URL(string: origin + url.path)!, body: body)
            }
        }
        let first = reporter("1.0.0")
        first.record(.bridgeMismatch)
        precondition(!first.enabled && first.entries.isEmpty)
        first.completeSetup(sharing: true)
        try await settle(first, count: 1)
        let app = reporter("1.1.0")
        try await settle(app, count: 2)
        for _ in 0..<10_000 { app.record(.invalidLayout) }
        app.flushBurst(.invalidLayout)
        try await settle(app, count: 3)
        let signature = try JSONDecoder().decode(DiagnosticReport.Signature.self, from: Data(app.entries[0].json.utf8))
        guard let stack = signature.stack, stack.offsets.count >= 2 else { throw CocoaError(.fileReadCorruptFile) }
        // Reuse actual offsets in a synthetic MetricKit tree. The relay must see only the
        // attributed Aven frames, even when the tree includes unrelated modules and paths.
        for offsets in [stack.offsets, stack.offsets, Array(stack.offsets.dropFirst())] {
            let tree = try crashTree(build: stack.build, offsets: offsets)
            app.crash(start: Date(), version: "1.1.0", osVersion: "15.2.0", code: .crashMemory) {
                DiagnosticImage.current?.crashStack(tree)
            }
        }
        try await settle(app, count: 5)
        app.setEnabled(false)
        app.record(.workspaceRead)
        let disabled = reporter("1.2.0")
        precondition(!disabled.enabled && disabled.entries.count == 5)
        for entry in disabled.entries { print(entry.json) }
        for channel in [DiagnosticsEnvironment.dev, .production] {
            let target = URL(string: origin + URL(string: channel.endpoint)!.path)!
            for code in DiagnosticReport.Code.allCases {
                let report = DiagnosticReport(platform: .macOS, osVersion: "15.2.0", version: "2.0.0", code: code)!
                guard await DiagnosticTransport.send(target, body: try report.body()) else {
                    throw URLError(.badServerResponse)
                }
            }
        }
        let redirect = await DiagnosticTransport.send(URL(string: origin + "/redirect")!, body: Data("{}".utf8))
        precondition(!redirect)
    }

    private func crashTree(build: UUID, offsets: [UInt32]) throws -> Data {
        var frames = [[String: Any]]()
        for offset in offsets.reversed() {
            frames = [
                [
                    "binaryName": "AvenUI.dylib", "binaryUUID": build.uuidString,
                    "offsetIntoBinaryTextSegment": offset, "subFrames": frames,
                    "address": 999999999, "path": "/Users/sensitive/Documents",
                ]
            ]
        }
        let foreign: [String: Any] = ["binaryName": "sensitive", "subFrames": frames]
        let thread: [String: Any] = ["threadAttributed": true, "callStackRootFrames": [foreign]]
        return try JSONSerialization.data(withJSONObject: ["callStacks": [thread]])
    }

    private func settle(_ app: BrowserDiagnostics, count: Int) async throws {
        for _ in 0..<500 {
            if app.entries.count == count && app.entries.allSatisfy({ $0.status == .accepted }) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw URLError(.timedOut)
    }
}

@_cdecl("runDiagnosticsProbe")
public func runDiagnosticsProbe() {
    guard CommandLine.arguments.count == 2, let port = UInt16(CommandLine.arguments[1]), port != 0 else { exit(2) }
    Task { @MainActor in
        do {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            do {
                defer { try? FileManager.default.removeItem(at: root) }
                try await RelayProbe(origin: "http://127.0.0.1:\(port)", root: root).run()
            }
            exit(0)
        } catch {
            print(error)
            exit(1)
        }
    }
}
