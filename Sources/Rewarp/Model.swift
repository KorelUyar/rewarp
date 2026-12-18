import AppKit
import Observation
import RewarpCore
import SwiftUI

/// One line in the capsule.
@MainActor @Observable final class Item: Identifiable {
    let id: UUID
    let file: URL
    let stem: String
    let oldEnding: String
    let newEnding: String
    let to: Format
    let oldName: String
    let started = Date()
    var state: Job.State
    var thumb: NSImage?
    /// Apple's model for a language is being loaded, after the person said yes.
    var downloading = false
    /// What the ending shows. Runs behind the real progress, so a conversion of 0.1 s can still be seen.
    var shown = 0.0

    init(_ j: Job) {
        id = j.id; file = j.file; to = j.to; oldName = j.oldName; state = j.state
        let name = ParsedName(j.file.lastPathComponent), old = ParsedName(j.oldName)
        stem = name?.stem ?? j.file.deletingPathExtension().lastPathComponent
        newEnding = (name?.modifiers.translate.map { ".\($0)" } ?? "") + "." + (name?.ext ?? j.to.rawValue)
        // clip+min.jpg keeps its ending: then the wish itself is what gets worked in.
        let same = old?.ext.lowercased() == name?.ext.lowercased()
        oldEnding = same ? Self.wish(j.file.lastPathComponent, stem: stem) ?? newEnding : "." + (old?.ext ?? j.from.rawValue)
    }

    private static func wish(_ name: String, stem: String) -> String? {
        let rest = name.dropFirst(stem.count)
        return rest.isEmpty ? nil : String(rest)
    }

    var isOver: Bool { switch state { case .waiting, .converting: return false; default: return true } }
}

@MainActor @Observable final class Model {
    static let shared = Model()

    private(set) var items: [Item] = []
    private(set) var recent: [Record] = []
    private(set) var storedBytes: Int64 = 0
    /// Undone while the popup is open: they stay in the list, greyed, until it closes.
    private(set) var justUndone: Set<UUID> = []
    private var undoneRecords: [Record] = []          // observed: a closed popup must not show a stale row when it opens again
    /// Counts the times the popup opened, so its rows arrive and its demo plays once each time.
    private(set) var opened = 0
    /// While the popup is open it shows the running conversions itself: the bubbles under the icon wait.
    @ObservationIgnored private(set) var popupShown = false
    func popupOpens() { opened += 1; popupShown = true; onChange() }
    func popupClosed() { justUndone = []; undoneRecords = []; popupShown = false; onChange() }

    enum Row: Identifiable {
        case now(Item), done(Record)
        var id: UUID { switch self { case .now(let i): return i.id; case .done(let r): return r.id } }
    }
    struct Section { let title: String; let rows: [Row] }

    var isEmpty: Bool { recent.isEmpty && undoneRecords.isEmpty && !items.contains(where: running) }

    /// Running, or done but not in the list below yet: the row stays until its record takes its place, so the list never blinks empty.
    private func running(_ i: Item) -> Bool {
        if case .done = i.state { return !recent.contains { $0.id == i.id } }
        return !i.isOver
    }

    /// Now, Today, Yesterday, Earlier: the newest 30.
    var sections: [Section] {
        var out: [Section] = []
        let now = items.filter(running).map(Row.now)
        if !now.isEmpty { out.append(Section(title: String(localized: "Now"), rows: now)) }
        let all = (recent + undoneRecords).sorted { $0.date > $1.date }.prefix(30)
        let cal = Calendar.current
        let groups: [(String, (Date) -> Bool)] = [(String(localized: "Today"), { cal.isDateInToday($0) }), (String(localized: "Yesterday"), { cal.isDateInYesterday($0) }),
                                                  (String(localized: "Earlier"), { !cal.isDateInToday($0) && !cal.isDateInYesterday($0) })]
        for (title, test) in groups {
            let rows = all.filter { test($0.date) }.map(Row.done)
            if !rows.isEmpty { out.append(Section(title: title, rows: rows)) }
        }
        return out
    }
    var paused = false { didSet { watch() } }
    @ObservationIgnored private(set) var engine: Engine?
    @ObservationIgnored private var watcher: RenameWatcher?
    /// Folders macOS doesn't let us read.
    private(set) var closed: [URL] = []
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var finderSeen = Date.distantPast
    @ObservationIgnored private var leaving: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored var hovering = false { didSet {
        guard hovering != oldValue else { return }
        if !hovering { items.filter(\.isOver).forEach { leave($0, after: 2) } } else { leaving.values.forEach { $0.cancel() } } } }

    func start(store: URL = Prefs.demoHome?.appendingPathComponent("originals") ?? Engine.defaultStore) {
        guard engine == nil else { return }
        do { engine = try Engine(store: store) { j in DispatchQueue.main.async { MainActor.assumeIsolated { Model.shared.take(j) } } } }
        catch { NSLog("Rewarp: no store: \(error)"); return }
        let n = NSWorkspace.shared.notificationCenter
        n.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if id == "com.apple.finder" { Model.shared.finderSeen = Date() } }
        }
        watch()
        Task { await tidy() }
        // The first text recognition on a Mac loads its model for over a minute. Better now, quietly, than on someone's first scan.
        if !UserDefaults.standard.bool(forKey: "visionReady") {
            Task.detached(priority: .background) {
                DocumentConverter.warmUp()
                UserDefaults.standard.set(true, forKey: "visionReady")
            }
        }
        let t = Timer(timeInterval: 6 * 3600, repeats: true) { _ in Task { @MainActor in await Model.shared.tidy() } }
        RunLoop.main.add(t, forMode: .common)
    }

    func watch() {
        watcher?.stop(); watcher = nil
        guard !paused, engine != nil else { return }
        // Looking into a folder once is what makes macOS ask for it, now and not in the middle of the first rename.
        // The question holds the caller until it is answered, so it is not asked on the main thread.
        let all = Prefs.shared.folders
        round += 1
        let mine = round
        Task {
            let open = await Task.detached { all.filter { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) != nil } }.value
            guard mine == round, !paused else { return }
            closed = all.filter { !open.contains($0) }
            watcher = RenameWatcher { old, new in DispatchQueue.main.async { MainActor.assumeIsolated { Model.shared.renamed(old, new) } } }
            watcher?.start(open)
        }
    }

    private func renamed(_ old: URL, _ new: URL) {
        // Only what a person renames: Finder is in front, or was a moment ago. Programs rename files all day.
        let inFinder = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" || Date().timeIntervalSince(finderSeen) < 2
        guard inFinder || !Prefs.shared.finderOnly else { return }
        Task { await engine?.renamed(old, to: new) }
    }

    private func tidy() async {
        if let days = Prefs.shared.keepDays { await engine?.expire(before: Date().addingTimeInterval(-Double(days) * 86_400)) }
        await reload()
    }

    private func reload() async {
        guard let engine else { return }
        recent = await engine.history.filter { !$0.undone }
        storedBytes = await engine.storedBytes
    }

    func take(_ j: Job) {
        let item: Item
        if let i = items.first(where: { $0.id == j.id }) { item = i } else {
            item = Item(j)
            // One card for one file: what was said about it before is no longer true.
            let before = items.filter { $0.isOver && $0.stem == item.stem && $0.file.deletingLastPathComponent() == item.file.deletingLastPathComponent() }
            before.forEach { leaving[$0.id]?.cancel(); leaving[$0.id] = nil }
            withAnimation(Self.spring) {
                items.removeAll { i in before.contains { $0.id == i.id } }
                items.insert(item, at: 0)
            }
        }
        withAnimation(.easeOut(duration: 0.2)) { item.state = j.state }
        switch j.state {
        case .waiting:
            Task { item.thumb = await Thumbnails.make(j.file, j.from.kind) }
        case .converting(let p):
            withAnimation(.linear(duration: 0.15)) { item.shown = max(item.shown, p * 0.96) }
        case .done(let r):
            withAnimation(.easeInOut(duration: 0.1 + 0.5 * (1 - item.shown))) { item.shown = 1 }
            if item.thumb == nil || r.modifiers.noBackground { Task { item.thumb = await Thumbnails.make(r.output, r.to.kind) } }
            leave(item, after: 6)
            Task { await reload() }
        case .restored:
            Task { item.thumb = await Thumbnails.make(j.file, j.to.kind) }
            withAnimation(.easeInOut(duration: 0.5)) { item.shown = 1 }
            leave(item, after: 3)
            Task { await reload() }
        case .failed: leave(item, after: 9)
        case .cancelled: leave(item, after: 0.4)
        }
        onChange()
    }

    static var spring: Animation { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.82) }

    private func leave(_ item: Item, after s: Double) {
        leaving[item.id]?.cancel()
        leaving[item.id] = Task {
            try? await Task.sleep(for: .seconds(s))
            guard !Task.isCancelled, !hovering else { return }
            remove(item)
        }
    }

    func remove(_ item: Item) {
        leaving[item.id]?.cancel(); leaving[item.id] = nil
        withAnimation(Self.spring) { items.removeAll { $0.id == item.id } }
        onChange()
    }

    /// Every original goes now; Undo stops working for them.
    func removeAllOriginals() {
        Task { await engine?.expire(before: Date().addingTimeInterval(60)); await reload() }
    }

    func cancel(_ item: Item) { Task { await engine?.cancel(item.id) } }

    func undo(_ r: Record) {
        Task {
            do {
                _ = try await engine?.undo(r.id)
                withAnimation(.easeInOut(duration: 0.3)) { justUndone.insert(r.id); undoneRecords.append(r) }
                if let i = items.first(where: { $0.id == r.id }) {
                    withAnimation(.easeInOut(duration: 0.35)) { i.shown = 0; i.state = .restored }
                    leave(i, after: 1.6)
                }
            } catch {
                if let i = items.first(where: { $0.id == r.id }) { i.state = .failed(error as? RewarpError ?? .failed("undo")) }
                NSSound.beep()
            }
            await reload()
        }
    }

    /// Translation languages to load: the capsule hands this to macOS, which asks in its own sheet.
    var languageAsk: (item: Item, from: String, to: String)?

    /// «Download» on a capsule that needs a model from Apple: load it, then do the same rename again.
    func download(_ item: Item) {
        guard case .failed(let e) = item.state else { return }
        switch e {
        case .needsSpeech(let id):
            guard #available(macOS 26, *) else { return }
            item.downloading = true
            leaving[item.id]?.cancel()
            Task {
                do { try await Speaker.install(id); item.downloading = false; retry(item) }
                catch { item.downloading = false; item.state = .failed(.noLanguage); leave(item, after: 9) }
            }
        case .needsLanguage(let a, let b):
            leaving[item.id]?.cancel()
            languageAsk = (item, a, b)
        default: break
        }
    }

    func retry(_ item: Item) {
        let old = item.file.deletingLastPathComponent().appendingPathComponent(item.oldName)
        remove(item)
        Task { await engine?.renamed(old, to: item.file) }
    }

    /// After a failure the file still has the new name with the old content: give it its name back.
    func nameBack(_ item: Item) {
        let old = item.file.deletingLastPathComponent().appendingPathComponent(item.oldName)
        if !FileManager.default.fileExists(atPath: old.path) { try? FileManager.default.moveItem(at: item.file, to: old) }
        remove(item)
    }

    // MARK: stills and demos

    func demo(_ items: [Item], recent: [Record] = [], stored: Int64 = 0, paused: Bool = false) { self.items = items; self.recent = recent; storedBytes = stored; self.paused = paused }
}

@MainActor @Observable final class Prefs {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    var folders: [URL] { didSet { d.set(folders.map(\.path), forKey: "folders"); Model.shared.watch() } }
    var finderOnly: Bool { didSet { d.set(finderOnly, forKey: "finderOnly") } }
    /// nil = keep the originals for ever.
    var keepDays: Int? { didSet { d.set(keepDays ?? 0, forKey: "keepDays") } }

    var setupDone: Bool { didSet { d.set(setupDone, forKey: "setupDone") } }
    var updates: Bool { didSet { d.set(updates, forKey: "updates") } }

    private init() {
        folders = d.stringArray(forKey: "folders").map { $0.map { URL(fileURLWithPath: $0, isDirectory: true) } } ?? Self.standard
        setupDone = d.bool(forKey: "setupDone")
        updates = d.object(forKey: "updates") as? Bool ?? true
        finderOnly = d.object(forKey: "finderOnly") as? Bool ?? true
        let k = d.object(forKey: "keepDays") as? Int ?? 30
        keepDays = k == 0 ? nil : k
    }

    /// Dev: `REWARP_DEMO_HOME=<dir>` runs the whole first start on <dir>/Desktop and so on, with the originals in <dir> too.
    nonisolated static var demoHome: URL? { ProcessInfo.processInfo.environment["REWARP_DEMO_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } }
    static var standard: [URL] {
        if let h = demoHome { return ["Desktop", "Downloads", "Documents"].map { h.appendingPathComponent($0, isDirectory: true) } }
        return [URL.desktopDirectory, URL.downloadsDirectory, URL.documentsDirectory].map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }
}

/// Finder's «Are you sure you want to change the extension?». Only touched when the person says so, and put back the same way.
enum FinderWarning {
    private static let key = "FXEnableExtensionChangeWarning" as CFString, finder = "com.apple.finder" as CFString
    static var isOn: Bool { CFPreferencesAppSynchronize(finder); return CFPreferencesCopyAppValue(key, finder) as? Bool ?? true }

    static func set(_ on: Bool) {
        CFPreferencesSetAppValue(key, on ? nil : kCFBooleanFalse, finder)
        CFPreferencesAppSynchronize(finder)
    }
}
