// Paneless – automatic updates with Sparkle (https://sparkle-project.org).
// Updates come from appcast.xml in the GitHub repository; every download is checked against the
// EdDSA public key in Info.plist (SUPublicEDKey) before it is installed.
// https://github.com/0xUP3K0/paneless · MIT License

import Cocoa
import Sparkle

@MainActor
final class Updates: NSObject, ObservableObject, SPUStandardUserDriverDelegate {
    static let shared = Updates()

    private var controller: SPUStandardUpdaterController?
    @Published private(set) var lastCheck: Date?

    /// Without a public key Sparkle refuses every update – then the updater stays off.
    var isAvailable: Bool { controller != nil }

    func start() {
        guard controller == nil else { return }
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        guard !key.isEmpty else {
            DiagLog.line("updates: no SUPublicEDKey in Info.plist – updater disabled")
            return
        }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                  userDriverDelegate: self)
        lastCheck = controller?.updater.lastUpdateCheckDate
    }

    @objc func checkForUpdates(_ sender: Any?) {
        guard let controller else { return }
        // Paneless usually runs without a Dock icon: show it while Sparkle's window is up.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        controller.checkForUpdates(sender)
    }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            objectWillChange.send()
        }
    }

    // MARK: SPUStandardUserDriverDelegate – Paneless lives in the background, so scheduled
    // update notices are shown "gently": bring the app forward only when there is something to show.

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                               forUpdate update: SUAppcastItem,
                                                               state: SPUUserUpdateState) {
        MainActor.assumeIsolated {
            guard handleShowingUpdate else { return }
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated {
            lastCheck = controller?.updater.lastUpdateCheckDate
            DockIcon.update()
        }
    }
}
