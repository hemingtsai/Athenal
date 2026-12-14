import AppKit
import AthenalCore

if CommandLine.arguments.contains("--session-host") {
    HostProcess.runHost()
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    app.run()
}
