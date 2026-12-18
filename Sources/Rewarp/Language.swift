import AppKit

/// English is the language of the source; German is in Resources/de.lproj. Stored as this app's own AppleLanguages,
/// so everything macOS draws for us follows. English unless the person picks another one.
enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en", german = "de"
    var id: String { rawValue }
    var name: String { self == .english ? "English" : "Deutsch" }

    static var current: AppLanguage { UserDefaults.standard.string(forKey: "appLanguage").flatMap(AppLanguage.init) ?? .english }

    /// Before the first text is looked up.
    static func applyAtLaunch() {
        if !CommandLine.arguments.contains("-AppleLanguages") { UserDefaults.standard.set([current.rawValue], forKey: "AppleLanguages") }
    }

    @MainActor static func select(_ l: AppLanguage) {
        guard l != current else { return }
        store(l)
        relaunch()
    }

    /// Takes effect at the next start. `launched` remembers the one this run started with.
    static func store(_ l: AppLanguage) {
        UserDefaults.standard.set(l.rawValue, forKey: "appLanguage")
        UserDefaults.standard.set([l.rawValue], forKey: "AppleLanguages")
    }
    static let launched = current

    @MainActor static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
        try? p.run()
        NSApp.terminate(nil)
    }
}
