import AppKit
import RewarpCore
import UniformTypeIdentifiers

/// The first start's «try it right here»: the bundled photo, converted for real inside the window.
/// It lives in Rewarp's own folder, so no folder permission is needed and nothing of the person's is touched.
@MainActor @Observable final class Trial {
    enum State: Equatable { case ready, converting(Double), done, failed }

    private(set) var state = State.ready
    /// The ending the sample has now, without the dot.
    private(set) var ending = "heic"
    private(set) var before: Int64 = 0
    private(set) var after: Int64 = 0
    /// «HEIF image», «JPEG image»: what Finder calls the file now, in the Mac's language.
    private(set) var kind = ""
    private(set) var picture: NSImage?
    /// How many conversions the person has made here.
    private(set) var conversions = 0
    private(set) var stem = "holiday"

    private let folder: URL
    private var original: URL?
    private var result: URL?

    init(folder: URL = Engine.defaultStore.deletingLastPathComponent().appendingPathComponent("Try", isDirectory: true)) {
        self.folder = folder
    }

    /// Puts a fresh copy of the sample in place, under this name. Safe to call again.
    func prepare(stem: String) {
        self.stem = stem
        let fm = FileManager.default
        try? fm.removeItem(at: folder)
        let o = folder.appendingPathComponent("original", isDirectory: true).appendingPathComponent("\(stem).heic")
        guard let src = Bundle.main.url(forResource: "holiday", withExtension: "heic"),
              (try? fm.createDirectory(at: o.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil,
              (try? fm.copyItem(at: src, to: o)) != nil else { state = .failed; return }
        original = o; result = nil; ending = "heic"
        before = Self.size(o); kind = Self.kind(o)
        if picture == nil { picture = NSImage(contentsOf: o) }
        state = .ready
    }

    /// Can the sample become this ending? Same rules as in Finder.
    func accepts(_ ending: String) -> Bool {
        guard let to = Format(ext: ending) else { return false }
        return (try? Converter.check(from: .heic, to: to, mods: Modifiers())) != nil
    }

    /// Converts the sample for real. Returns false if it didn't work.
    @discardableResult func convert(to ending: String) async -> Bool {
        guard let o = original, let to = Format(ext: ending) else { return false }
        state = .converting(0)
        let out = folder.appendingPathComponent("\(stem).\(to.rawValue)"), step = folder.appendingPathComponent(".step.\(to.rawValue)")
        let fm = FileManager.default
        try? fm.removeItem(at: step)
        do {
            _ = try await Converter.convert(o, from: .heic, to: to, mods: Modifiers(), output: step) { p in
                Task { @MainActor [weak self] in if case .converting = self?.state { self?.state = .converting(p) } }
            }
            if let result { try? fm.removeItem(at: result) }
            try? fm.removeItem(at: out)
            try fm.moveItem(at: step, to: out)
            result = out; self.ending = to.rawValue
            after = Self.size(out); kind = Self.kind(out)
            conversions += 1
            state = .done
            return true
        } catch {
            try? fm.removeItem(at: step)
            state = .failed
            return false
        }
    }

    /// The original is back: the converted file goes, the sample is the HEIC again.
    func undo() {
        if let result { try? FileManager.default.removeItem(at: result) }
        result = nil; ending = "heic"
        if let original { kind = Self.kind(original) }
        state = .ready
    }

    /// Removes the folder when the first start is over.
    func finish() { try? FileManager.default.removeItem(at: folder) }

    private static func size(_ u: URL) -> Int64 { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int64) ?? 0 }
    private static func kind(_ u: URL) -> String { UTType(filenameExtension: u.pathExtension)?.localizedDescription ?? u.pathExtension.uppercased() }
}

/// Where the menu bar icon is on screen, for the flight at the end of the first start.
@MainActor enum MenuBarSpot {
    static weak var button: NSStatusBarButton?

    /// The icon's frame in screen points.
    static var frame: CGRect? {
        guard let b = button, let w = b.window else { return nil }
        return w.convertToScreen(b.convert(b.bounds, to: nil))
    }

    /// False when the menu bar is too full to show it, or it sits under the notch.
    static var isVisible: Bool {
        guard let b = button, let w = b.window, w.occlusionState.contains(.visible), let f = frame, f.width > 0,
              let s = w.screen ?? NSScreen.screens.first(where: { $0.frame.intersects(f) }) else { return false }
        guard s.frame.contains(f) else { return false }
        if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            let notch = (s.frame.minX + l.width)...(s.frame.maxX - r.width)
            if f.maxX > notch.lowerBound && f.minX < notch.upperBound { return false }
        }
        return true
    }
}
