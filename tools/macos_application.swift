import AppKit
import Darwin

let arguments = CommandLine.arguments
if arguments.count >= 5, arguments[1] == "launch" {
    // Ask Launch Services to start the bundle so macOS associates capture with the browser.
    let installed = URL(fileURLWithPath: arguments[2], isDirectory: true)
    let bundle = URL(fileURLWithPath: arguments[3], isDirectory: true).resolvingSymlinksInPath()
    guard installed.resolvingSymlinksInPath() == bundle else { exit(2) }
    let executable = bundle.appendingPathComponent("Contents/MacOS/Aven")
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.activates = false
    configuration.addsToRecentItems = false
    configuration.arguments = Array(arguments.dropFirst(5))
    configuration.environment = ["AVEN_WORKSPACE_PATH": arguments[4]]
    NSWorkspace.shared.openApplication(at: installed, configuration: configuration) { app, error in
        guard error == nil, let app, app.processIdentifier > 0,
            installed.resolvingSymlinksInPath() == bundle,
            app.bundleURL?.resolvingSymlinksInPath() == bundle,
            app.executableURL?.resolvingSymlinksInPath() == executable
        else { exit(2) }
        FileHandle.standardOutput.write(Data("\(app.processIdentifier)\n".utf8))
        exit(0)
    }
    dispatchMain()
}

guard arguments.count == 4, let pid = Int32(arguments[2]), pid > 0,
    ["activate", "quit"].contains(arguments[1])
else { exit(2) }
let expected = URL(fileURLWithPath: arguments[3]).resolvingSymlinksInPath()
let deadline = Date().addingTimeInterval(arguments[1] == "quit" ? 5 : 240)
repeat {
    if let application = NSRunningApplication(processIdentifier: pid) {
        guard application.executableURL?.resolvingSymlinksInPath() == expected else { exit(2) }
        if arguments[1] == "quit" { exit(application.terminate() ? 0 : 2) }
        if application.isFinishedLaunching {
            exit(application.activate(options: [.activateAllWindows]) ? 0 : 2)
        }
    }
    if kill(pid, 0) != 0 && errno == ESRCH { exit(2) }
    RunLoop.current.run(until: Date().addingTimeInterval(0.1))
} while Date() < deadline
exit(2)
