import AppKit

// "Araso Settings.app", in an Applications folder: opens the settings window of the installed input
// method (`Araso --settings`), also before Araso is added to the input sources (#137), and quits.
// The input method's own bundle can't be opened for that: without arguments it starts a second
// IMKServer (#23). This one has another bundle identifier, so macOS never takes it for the input
// method, nor `Registration.forgetOtherCopies` for another copy of it.

let inputMethod = "com.nyttastudio.inputmethod.Araso"

/// The installed copy, by its folder: asked by bundle identifier, LaunchServices may give a build.
let installed = [URL(fileURLWithPath: "/Library"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")]
    .map { $0.appendingPathComponent("Input Methods/Araso.app") }
    .first { FileManager.default.fileExists(atPath: $0.path) }

@MainActor func fail(_ title: String, _ detail: String) -> Never {
    NSApplication.shared.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.runModal()
    exit(1)
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    guard let installed else {
        fail(NSLocalizedString("Araso isn't installed", comment: ""),
             NSLocalizedString("Install Araso again, then open its settings here.", comment: ""))
    }
    // A settings window already open comes forward, on the tab it shows. It has the input method's
    // bundle identifier, but only the window's process is a regular app.
    if let window = NSRunningApplication.runningApplications(withBundleIdentifier: inputMethod)
        .first(where: { $0.activationPolicy == .regular }) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(inputMethod + ".showSettings"), object: nil, userInfo: nil, deliverImmediately: true)
        if #available(macOS 14, *) { NSApplication.shared.yieldActivation(to: window) }
        window.activate()
        exit(0)
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true // the input method itself may be running
    configuration.arguments = ["--settings"]
    NSWorkspace.shared.openApplication(at: installed, configuration: configuration) { _, error in
        let message = error?.localizedDescription
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let message { fail(NSLocalizedString("Couldn't open Araso's settings", comment: ""), message) }
                exit(0)
            }
        }
    }
    NSApplication.shared.run()
}
