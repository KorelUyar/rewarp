import AppKit
import RewarpCore

/// Takes over from the test builds that were called Suffix: settings once, originals whenever there are some.
@MainActor enum Earlier {
    private static let id = "com.koreluyar.suffix"

    static func takeOver() {
        let env = ProcessInfo.processInfo.environment
        guard env["REWARP_DEMO_FOLDER"] == nil, env["REWARP_DEMO_HOME"] == nil else { return }
        // Two apps on the same folders would both answer one rename.
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        running.forEach { $0.terminate() }
        let end = Date().addingTimeInterval(4)
        while running.contains(where: { !$0.isTerminated }), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        guard running.allSatisfy(\.isTerminated) else { return }      // next time
        let mine = UserDefaults.standard
        if !mine.bool(forKey: "tookOver") {
            // Not setupDone: the new first start is to be seen.
            for key in ["folders", "finderOnly", "keepDays", "updates", "appLanguage", "visionReady"] where mine.object(forKey: key) == nil {
                if let v = CFPreferencesCopyAppValue(key as CFString, id as CFString) { mine.set(v, forKey: key) }
            }
            mine.set(true, forKey: "tookOver")
        }
        Migration.moveOriginals(from: URL.applicationSupportDirectory.appendingPathComponent("Suffix/Originals", isDirectory: true), to: Engine.defaultStore)
    }
}
