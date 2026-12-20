import Darwin
import Dispatch

guard let image = dlopen("./AvenUI.dylib", RTLD_NOW | RTLD_LOCAL),
    let run = dlsym(image, "runDiagnosticsProbe")
else { exit(2) }
unsafeBitCast(run, to: (@convention(c) () -> Void).self)()
dispatchMain()
