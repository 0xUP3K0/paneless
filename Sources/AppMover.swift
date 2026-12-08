// Paneless – offers to move the app into the Applications folder when started from a disk image or Downloads.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa

@MainActor
enum AppMover {
    private static let dontAskKey = "dontAskToMoveToApplications"

    private static var isInApplications: Bool {
        let path = Bundle.main.bundlePath
        let userApps = NSHomeDirectory() + "/Applications/"
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApps)
    }

    /// Returns true if the app is being moved (and will relaunch from Applications).
    @discardableResult
    static func offerToMoveIfNeeded() -> Bool {
        guard !isInApplications, !UserDefaults.standard.bool(forKey: dontAskKey) else { return false }

        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Move Paneless to your Applications folder?"
        alert.informativeText = "Paneless is running from \(Bundle.main.bundlePath.hasPrefix("/Volumes/") ? "the disk image" : "outside the Applications folder"). "
            + "Moving it to Applications lets it start at login and keeps its permissions working."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        let answer = alert.runModal()
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: dontAskKey) }
        guard answer == .alertFirstButtonReturn else { return false }
        return move()
    }

    private static func move() -> Bool {
        let fm = FileManager.default
        let source = Bundle.main.bundleURL
        let candidates = [URL(fileURLWithPath: "/Applications"),
                          URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications")]
        for folder in candidates {
            let dest = folder.appendingPathComponent("Paneless.app")
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                if fm.fileExists(atPath: dest.path) { try fm.trashItem(at: dest, resultingItemURL: nil) }
                try fm.copyItem(at: source, to: dest)
                // The user already chose to open this app, so the copy doesn't need the download
                // quarantine flag again.
                run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", dest.path])
                // Remove the old copy unless it lives on a (read-only) disk image or was translocated.
                let src = source.path
                if !src.hasPrefix("/Volumes/") && !src.contains("/AppTranslocation/") {
                    try? fm.trashItem(at: source, resultingItemURL: nil)
                }
                relaunch(at: dest)
                return true
            } catch {
                continue // e.g. /Applications not writable → try ~/Applications
            }
        }
        let alert = NSAlert()
        alert.messageText = "Couldn't move Paneless"
        alert.informativeText = "Please drag Paneless.app into your Applications folder manually."
        alert.runModal()
        return false
    }

    private static func run(_ tool: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        try? p.run()
        p.waitUntilExit()
    }

    private static func relaunch(at url: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", url.path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
