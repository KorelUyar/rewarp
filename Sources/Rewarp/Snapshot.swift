import AppKit
import RewarpCore
import SwiftUI

/// Dev: `Rewarp --snapshot <dir> <photo>` (a clip.jpg next to the photo becomes the picture of the clip) draws the surfaces into PNGs, light and dark, without showing a window.
@MainActor enum Snapshot {
    static func run(_ dir: URL, photo: URL) {
        let thumb = NSImage(contentsOf: photo), clip = NSImage(contentsOf: photo.deletingLastPathComponent().appendingPathComponent("clip.jpg")) ?? thumb
        func item(_ old: String, _ new: String, _ state: Job.State, _ shown: Double, from: Format = .heic, to: Format = .jpg) -> Item {
            let i = Item(Job(id: UUID(), file: URL(fileURLWithPath: "/x/\(new)"), oldName: old, from: from, to: to, modifiers: Modifiers(), state: state))
            i.thumb = old.hasPrefix("clip") ? clip : thumb; i.shown = shown
            return i
        }
        func record(_ old: String, _ new: String, _ a: Int64, _ b: Int64, _ re: Bool = false) -> Record { .demo(old, photo.deletingLastPathComponent().appendingPathComponent(new), a, b, re) }
        let done = record("holiday.heic", "holiday.jpg", 267_425, 187_028)
        for dark in [false, true] {
            let t = dark ? "dark" : "light"
            func rows(_ name: String, _ items: [Item]) {
                Model.shared.demo(items)
                save(CapsuleStack(model: .shared).background(dark ? Color(white: 0.3) : Color(red: 0.75, green: 0.82, blue: 0.88)), dir, "\(name)-\(t)", dark)
            }
            rows("capsule-run", [item("holiday.heic", "holiday.jpg", .converting(0.1), 0.12), item("holiday.heic", "holiday.jpg", .converting(0.5), 0.5), item("clip.mov", "clip+5mb.mp4", .converting(0.8), 0.82, from: .mov, to: .mp4)])
            rows("capsule-turn", [0.96, 0.975, 1].map { item("clip.mp4", "clip+5mb.mp4", .converting($0), $0, from: .mp4, to: .mp4) })
            rows("capsule-end", [item("holiday.heic", "holiday.jpg", .done(done), 1), item("A very long file name from a camera or a scanner.heic", "A very long file name from a camera or a scanner+min.jpg", .done(done), 1),
                                 item("clip.mov", "clip.docx", .failed(.unsupported(from: .mov, to: .docx)), 0, from: .mov, to: .docx)])
            rows("capsule-wish", [item("clip.mp4", "clip+5mb.mp4", .converting(0.4), 0.4, from: .mp4, to: .mp4), item("clip.mov", "clip.mp4", .done(record("clip.mov", "clip.mp4", 5, 5, true)), 1, from: .mov, to: .mp4)])
            let folder = photo.deletingLastPathComponent()
            func m(_ f: (inout Modifiers) -> Void) -> Modifiers { var x = Modifiers(); f(&x); return x }
            let recent: [Record] = [
                .demo("brief.docx", folder.appendingPathComponent("brief.en.docx"), 46_000, 48_000, from: .docx, to: .docx, mods: m { $0.translate = "en" }, ago: 60),
                .demo("Scans", folder.appendingPathComponent("Scans.pdf"), 9_000_000, 3_100_000, from: .pdf, to: .pdf, merged: 12, ago: 360),
                .demo("holiday.heic", folder.appendingPathComponent("holiday.jpg"), 267_000, 501_000, from: .heic, to: .jpg, ago: 140),
                .demo("menu.jpg", folder.appendingPathComponent("menu.en.txt"), 1_800_000, 2_000, from: .jpg, to: .txt, mods: m { $0.translate = "en" }, ago: 1200),
                .demo("clip.mov", folder.appendingPathComponent("clip.mp4"), 64_000_000, 24_600_000, from: .mov, to: .mp4, mods: m { $0.maxBytes = 25_000_000 }, ago: 90_000),
            ]
            Model.shared.demo([])
            save(MenuView(model: .shared).background(Look.ground), dir, "menu-empty-\(t)", dark)
            Model.shared.demo([], recent: recent, stored: 79_000_000)
            save(MenuView(model: .shared).background(Look.ground), dir, "menu-\(t)", dark)
            Model.shared.demo([item("talk.mp4", "talk.en.srt", .converting(0.62), 0.62, from: .mp4, to: .srt)], recent: Array(recent.prefix(3)), stored: 79_000_000)
            save(MenuView(model: .shared).background(Look.ground), dir, "menu-now-\(t)", dark)
            Model.shared.demo([], recent: Array(recent.prefix(3)), stored: 79_000_000, paused: true)
            save(MenuView(model: .shared).background(Look.ground), dir, "menu-paused-\(t)", dark)
            Model.shared.demo([], recent: recent, stored: 1_200_000_000)
            for p in SettingsView.Pane.allCases { save(SettingsView(start: p), dir, "settings-\(p.rawValue)-\(t)", dark) }
        }
        exit(0)
    }

    private static func save(_ v: some View, _ dir: URL, _ name: String, _ dark: Bool) {
        let h = NSHostingView(rootView: v)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: h.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = h
        h.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(h.bounds.width * 2), pixelsHigh: Int(h.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        r.size = h.bounds.size
        h.cacheDisplay(in: h.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
    }
}
