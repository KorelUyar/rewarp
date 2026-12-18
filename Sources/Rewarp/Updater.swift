import AppKit
import Observation
import Security
import RewarpCore

/// Looks for a newer version once a day and replaces the app in place when the person says so.
/// Without `RewarpUpdateRepo` in the Info.plist it is off and never goes online.
@MainActor @Observable final class Updater {
    static let shared = Updater()
    enum State: Equatable { case idle, checking, upToDate, working, failed(String) }
    struct Problem: Error { let text: String }

    private(set) var latest: Release?
    private(set) var state = State.idle
    @ObservationIgnored private var timer: Timer?

    nonisolated static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    nonisolated static var repo: String? { (Bundle.main.infoDictionary?["RewarpUpdateRepo"] as? String).flatMap { $0.isEmpty ? nil : $0 } }

    func start() {
        guard Self.repo != nil else { return }
        let t = Timer(timeInterval: 1800, repeats: true) { _ in MainActor.assumeIsolated { Updater.shared.checkIfDue() } }
        RunLoop.main.add(t, forMode: .common); timer = t
        checkIfDue()
    }

    private func checkIfDue() {
        guard Prefs.shared.updates, Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "lastUpdateCheck") > 20 * 3600 else { return }
        check()
    }

    func check() {
        guard let repo = Self.repo, state != .checking, state != .working else { return }
        state = .checking
        Task {
            var q = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!, timeoutInterval: 20)
            q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            q.setValue("Rewarp/\(Self.version)", forHTTPHeaderField: "User-Agent")
            guard let (data, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200 else {
                state = .failed(String(localized: "Couldn’t look for updates")); return
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpdateCheck")
            latest = Release(github: data, repo: repo, asset: "Rewarp.zip").flatMap { Release.isNewer($0.version, than: Self.version) ? $0 : nil }
            state = latest == nil ? .upToDate : .idle
        }
    }

    func install() {
        guard let release = latest, state != .working else { return }
        state = .working
        Task {
            do {
                let (file, r) = try await URLSession.shared.download(from: release.zip)
                guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(text: String(localized: "The download failed")) }
                let app = Bundle.main.bundleURL
                try await Task.detached { try Self.replace(app, with: file) }.value
                AppLanguage.relaunch()
            } catch { state = .failed((error as? Problem)?.text ?? String(localized: "The download failed")) }
        }
    }

    /// The new app must carry the very identity this one has (bundle id and certificate) and be newer. Otherwise nothing is touched.
    nonisolated static func replace(_ target: URL, with zip: URL) throws {
        let wrong = Problem(text: String(localized: "The update isn’t genuine, nothing was changed"))
        let fm = FileManager.default
        // Beside the app, so the last step is a swap on one volume.
        guard let work = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true) else {
            throw Problem(text: String(localized: "No permission to replace the app"))
        }
        defer { try? fm.removeItem(at: work) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, work.path]
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        let app = work.appendingPathComponent("Rewarp.app")
        guard p.terminationStatus == 0, let own = ownRequirement() else { throw wrong }
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, own) == errSecSuccess,
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let v = info["CFBundleShortVersionString"] as? String, Release.isNewer(v, than: version) else { throw wrong }
        do { _ = try fm.replaceItemAt(target, withItemAt: app) } catch { throw Problem(text: String(localized: "No permission to replace the app")) }
    }

    /// What macOS itself uses to recognise this app. An unsigned build has no certificate in it and can't update.
    private nonisolated static func ownRequirement() -> SecRequirement? {
        var me: SecCode?, still: SecStaticCode?, r: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still,
              SecCodeCopyDesignatedRequirement(still, [], &r) == errSecSuccess, let r,
              SecRequirementCopyString(r, [], &text) == errSecSuccess, let s = text as String?,
              s.contains("identifier"), s.contains("certificate leaf") else { return nil }
        return r
    }
}
