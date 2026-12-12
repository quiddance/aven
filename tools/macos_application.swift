import AppKit
import Darwin

let arguments = CommandLine.arguments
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
