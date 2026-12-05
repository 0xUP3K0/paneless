// Paneless – Entry point.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory) // Dock icon appears while the window is open
    withExtendedLifetime(delegate) { app.run() }
}
