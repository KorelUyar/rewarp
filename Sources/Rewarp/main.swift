import AppKit

if CommandLine.arguments.count == 1 || CommandLine.arguments[1].hasPrefix("-psn") { MainActor.assumeIsolated { Earlier.takeOver() } }     // before the language and the settings are read
AppLanguage.applyAtLaunch()
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let a = CommandLine.arguments
    if a.count >= 4, a[1] == "--snapshot" {
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in MainActor.assumeIsolated { Snapshot.run(URL(fileURLWithPath: a[2]), photo: URL(fileURLWithPath: a[3])) } }
        app.run()
    }
    if a.count == 3, a[1] == "--install-update" {       // dev: the last part of an update, with a zip from disk, on this very bundle
        do { try Updater.replace(Bundle.main.bundleURL, with: URL(fileURLWithPath: a[2])); print("replaced"); exit(0) } catch { print("refused: \((error as? Updater.Problem)?.text ?? "\(error)")"); exit(1) }
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
