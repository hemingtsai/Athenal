import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = DaemonAppDelegate()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}
