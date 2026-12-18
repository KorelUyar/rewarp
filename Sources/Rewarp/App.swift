import AppKit
import RewarpCore
import SwiftUI

extension Notification.Name { static let rewarpShowWelcome = Notification.Name("rewarp.showWelcome") }

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    func popoverDidClose(_ n: Notification) { Model.shared.popupClosed() }

    private let item = NSStatusBar.system.statusItem(withLength: 24)
    private let popover = NSPopover()
    private var panel: CapsulePanel?
    private var settings: NSWindow?
    private var setup: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.setAccessibilityLabel("Rewarp")
        MenuBarSpot.button = item.button
        drawIcon()
        panel = CapsulePanel(icon: item.button)
        popover.behavior = .transient
        popover.delegate = self
        let host = NSHostingController(rootView: MenuView(model: .shared, openSettings: { [weak self] in self?.showSettings() }))
        host.sizingOptions = [.preferredContentSize]          // or the popover opens at a stock size and grows off the screen
        popover.contentViewController = host
        Model.shared.onChange = { [weak self] in self?.panel?.refresh(); self?.drawIcon() }
        let env = ProcessInfo.processInfo.environment
        if FirstStart.autoplay, let a = env["REWARP_DEMO_APPEARANCE"] { NSApp.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }   // dev recordings
        #if REWARP_DEV
        demoRemote()
        if env["REWARP_PRETEND_OLD_MAC"] != nil { NewMac.pretendOld = true }       // shows what macOS 14 and 15 say
        #endif
        if let dir = env["REWARP_DEMO_FOLDER"] {              // dev: watch one folder, keep everything else of the person out of it
            let u = URL(fileURLWithPath: dir, isDirectory: true)
            Prefs.shared.folders = [u]
            Prefs.shared.finderOnly = env["REWARP_DEMO_ANY"] == nil
            Model.shared.start(store: u.deletingLastPathComponent().appendingPathComponent("originals"))
        } else if Prefs.shared.setupDone { Model.shared.start() } else { showSetup() }      // nothing is watched before the person has said where
        Updater.shared.start()
        // Settings → About can play the welcome again; a new version never replays it by itself.
        NotificationCenter.default.addObserver(forName: .rewarpShowWelcome, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.settings?.orderOut(nil); self?.showSetup() }
        }
    }

    @objc private func toggle() {
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        if !Prefs.shared.setupDone, Model.shared.engine == nil { setup == nil ? showSetup() : setup?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        if let h = popover.contentViewController as? NSHostingController<MenuView> { popover.contentSize = h.sizeThatFits(in: CGSize(width: 340, height: 900)) }
        Model.shared.popupOpens()
        // It opens with the system's animation; once open, a height change is not animated by AppKit (that slid the
        // header down for a frame): SwiftUI moves the body itself, and the header stays at the top edge.
        popover.animates = true
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.popover.animates = false }
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showSetup() {
        if let setup { NSApp.activate(ignoringOtherApps: true); setup.makeKeyAndOrderFront(nil); return }
        let fs = FirstStart()
        let host = NSHostingController(rootView: FirstStartView(fs: fs))
        host.sizingOptions = []          // the frame is 640 × 580 with the title bar inside it, not on top
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 580), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.contentViewController = host
        w.title = "Rewarp"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.isMovableByWindowBackground = true
        w.backgroundColor = NSColor(Look.ground)
        w.isReleasedWhenClosed = false
        w.setFrame(NSRect(x: 0, y: 0, width: 640, height: 580), display: false)     // the outer frame: the content view fills it under the title bar
        w.center()
        fs.close = { [weak self] in self?.setup?.close(); self?.setup = nil; self?.restartIfLanguageChanged() }
        fs.finish = { [weak self, weak fs] folders in
            guard let self, let fs, let w = self.setup else { return }
            guard let b = self.item.button, MenuBarSpot.isVisible, !(FirstStart.autoplay && ProcessInfo.processInfo.environment["REWARP_DEMO_FULLBAR"] != nil) else { fs.go(.full); return }
            if !FirstStart.reduceMotion { withAnimation(.easeOut(duration: 0.26)) { fs.leaving = true } }
            Flight.run(from: w, button: b, t: fs.t, folders: folders) { [weak self] in self?.restartIfLanguageChanged() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.setup?.close(); self?.setup = nil }
        }
        setup = w
        if FirstStart.autoplay {                              // dev recordings: started from a terminal, it would open behind
            w.level = .floating
            #if REWARP_DEV
            backdrop()
            #endif
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    #if REWARP_DEV
    /// Dev recordings: a shell opens the popup and the settings panes with
    /// `rewarp.demo` distributed notifications (object: popup, close, settings, general, folders, originals, about).
    private func demoRemote() {
        if let a = ProcessInfo.processInfo.environment["REWARP_DEMO_APPEARANCE"] { NSApp.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("rewarp.demo"), object: nil, queue: .main) { n in
            let what = n.object as? String ?? ""
            MainActor.assumeIsolated {
                switch what {
                case "popup": self.popover.appearance = NSApp.appearance; if !self.popover.isShown { self.toggle() }
                case "close": self.popover.performClose(nil); self.settings?.orderOut(nil)
                case "settings": self.showSettings(); self.settings?.level = .floating; NSApp.activate(ignoringOtherApps: true); self.settings?.makeKeyAndOrderFront(nil)
                default: if let p = SettingsView.Pane(rawValue: what) { DemoPane.shared.pane = p }
                }
            }
        }
    }

    /// Dev recordings: the desktop picture over everything else on screen, under the menu bar and the window.
    private var backdropWindow: NSWindow?
    private func backdrop() {
        guard let screen = NSScreen.main else { return }
        let f = screen.frame
        let w = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.backgroundColor = NSColor(srgbRed: 0.62, green: 0.73, blue: 0.70, alpha: 1)
        if let u = NSWorkspace.shared.desktopImageURL(for: screen), let i = NSImage(contentsOf: u) {
            let v = NSImageView(frame: NSRect(origin: .zero, size: f.size)); v.image = i; v.imageScaling = .scaleAxesIndependently
            w.contentView = v
        }
        w.orderFrontRegardless()
        backdropWindow = w
    }

    #endif

    /// The first start can switch the language live; the menu and settings follow after one quiet restart.
    private func restartIfLanguageChanged() {
        if AppLanguage.current != AppLanguage.launched { AppLanguage.relaunch() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if Prefs.shared.setupDone { showSettings() } else { showSetup() }
        return false
    }

    private func showSettings() {
        popover.performClose(nil)
        if settings == nil {
            var w: NSWindow!
            let host = NSHostingController(rootView: SettingsView(setTitle: { t in w?.title = t }))
            host.sizingOptions = [.preferredContentSize]          // the window follows the pane's height
            w = NSWindow(contentViewController: host)
            w.title = SettingsView.Pane.general.title              // the pane's name, like the panes after it
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.backgroundColor = .windowBackgroundColor
            w.isReleasedWhenClosed = false
            w.center()
            settings = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    private func drawIcon() {
        let running = Model.shared.items.filter { !$0.isOver }
        item.button?.image = MenuIcon.image(progress: running.isEmpty ? nil : running.map { i -> Double in if case .converting(let p) = i.state { return p }; return 0 }.reduce(0, +) / Double(running.count))
    }
}

/// The ribbon of the app icon. While converting it fills up from left to right.
enum MenuIcon {
    private static let mark = NSImage(named: "menubar-mark")       // PNGs in three sizes: macOS draws the SVG's mask too coarse

    static func image(progress: Double?) -> NSImage {
        let i = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in
            guard let mark else { return false }
            guard let progress else { mark.draw(in: r); return true }
            mark.draw(in: r, from: .zero, operation: .sourceOver, fraction: 0.35)
            NSGraphicsContext.saveGraphicsState()
            NSRect(x: r.minX, y: r.minY, width: r.width * min(1, max(0.08, progress)), height: r.height).clip()
            mark.draw(in: r, from: .zero, operation: .copy, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        i.isTemplate = true
        return i
    }
}
