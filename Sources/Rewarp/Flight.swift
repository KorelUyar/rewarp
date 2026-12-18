import AppKit
import QuartzCore
import SwiftUI

/// The end of the first start: the icon flies from the window into the menu bar, the item bumps, a note opens under it.
@MainActor enum Flight {
    private static var overlay: NSPanel?
    private static var note: NSPanel?
    private static var monitors: [Any] = []

    static func run(from window: NSWindow, button: NSStatusBarButton, t: Tr, folders: [URL], then: @escaping () -> Void) {
        let reduce = FirstStart.reduceMotion
        let start = CGPoint(x: window.frame.midX, y: window.frame.midY)
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.26; c.timingFunction = CAMediaTimingFunction(name: .easeOut); window.animator().alphaValue = 0 } completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                if reduce { open(button, t, folders, then); return }
                fly(from: start, to: button) { open(button, t, folders, then) }
            }
        }
    }

    private static func fly(from a: CGPoint, to button: NSStatusBarButton, done: @escaping () -> Void) {
        guard let target = MenuBarSpot.frame, let screen = button.window?.screen ?? NSScreen.main,
              let cg = NSApp.applicationIconImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { done(); return }
        let s = screen.frame
        let p = NSPanel(contentRect: s, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
        p.level = .statusBar; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let v = NSView(frame: NSRect(origin: .zero, size: s.size)); v.wantsLayer = true
        p.contentView = v
        let icon = CALayer()
        icon.contents = cg; icon.contentsGravity = .resizeAspect
        icon.bounds = CGRect(x: 0, y: 0, width: 140 * 1.242, height: 140 * 1.242)
        let from = CGPoint(x: a.x - s.minX, y: a.y - s.minY), to = CGPoint(x: target.midX - s.minX, y: target.midY - s.minY)
        let mid = CGPoint(x: from.x + (to.x - from.x) * 0.55, y: from.y + (to.y - from.y) * 0.8)
        icon.position = to; icon.transform = CATransform3DMakeScale(0.13, 0.13, 1)
        v.layer?.addSublayer(icon)
        overlay = p
        p.orderFrontRegardless()
        button.alphaValue = 0

        let d = 1.15, times: [NSNumber] = [0, 0.28, 0.7, 1]
        let curves = [CAMediaTimingFunction(controlPoints: 0.5, 0, 0.3, 1), CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)]
        let pos = CAKeyframeAnimation(keyPath: "position")
        pos.values = [from, from, mid, to].map { NSValue(point: $0) }; pos.keyTimes = times; pos.timingFunctions = curves
        let scale = CAKeyframeAnimation(keyPath: "transform.scale")
        scale.values = [0.7, 1, 0.45, 0.13]; scale.keyTimes = times; scale.timingFunctions = curves
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 1]; fade.keyTimes = times
        let g = CAAnimationGroup(); g.animations = [pos, scale, fade]; g.duration = d
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                button.alphaValue = 1
                bump(button)
                let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = 1; f.toValue = 0; f.duration = 0.16
                icon.opacity = 0; icon.add(f, forKey: "out")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { overlay?.orderOut(nil); overlay = nil }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { done() }
            }
        }
        icon.add(g, forKey: "flight")
        CATransaction.commit()
    }

    /// 1 → 1.35 → 1 around the button's centre, springy.
    private static func bump(_ b: NSStatusBarButton) {
        b.wantsLayer = true
        guard let l = b.layer else { return }
        let c = CGPoint(x: b.bounds.midX, y: b.bounds.midY)
        func at(_ s: CGFloat) -> NSValue {
            var t = CATransform3DMakeTranslation(c.x, c.y, 0); t = CATransform3DScale(t, s, s, 1); t = CATransform3DTranslate(t, -c.x, -c.y, 0)
            return NSValue(caTransform3D: t)
        }
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = [1, 1.35, 0.94, 1.03, 1].map { at($0) }
        a.keyTimes = [0, 0.3, 0.6, 0.82, 1]
        a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 4)
        a.duration = 0.42
        l.add(a, forKey: "bump")
    }

    private static func open(_ button: NSStatusBarButton, _ t: Tr, _ folders: [URL], _ then: @escaping () -> Void) {
        guard let f = MenuBarSpot.frame else { then(); return }
        button.highlight(true)
        let host = NSHostingView(rootView: Note(t: t, folders: folders) { close(button, then) })
        let size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size.width, height: size.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.level = .statusBar
        p.contentView = host
        let screen = button.window?.screen ?? NSScreen.main
        var x = f.midX - size.width / 2
        if let s = screen?.visibleFrame { x = min(max(x, s.minX + 8), s.maxX - size.width - 8) }
        p.setFrameTopLeftPoint(NSPoint(x: x, y: f.minY + 12))     // the card's own shadow room is in the view
        note = p
        p.orderFrontRegardless()
        let out = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in MainActor.assumeIsolated { close(button, then) } }
        let inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { e in
            if e.window !== note { MainActor.assumeIsolated { close(button, then) } }
            return e
        }
        monitors = [out, inside].compactMap { $0 }
        if FirstStart.autoplay { DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { close(button, then) } }
    }

    private static func close(_ button: NSStatusBarButton, _ then: @escaping () -> Void) {
        guard let n = note else { return }
        note = nil
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        button.highlight(false)
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.18; n.animator().alphaValue = 0 } completionHandler: {
            MainActor.assumeIsolated { n.orderOut(nil); then() }
        }
    }
}

private struct Note: View {
    let t: Tr, folders: [URL]
    let close: () -> Void
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: t("Rewarp lives up here now.")).font(.system(size: 15, weight: .semibold))
            Text(verbatim: body(folders)).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button(t("Got it"), action: close).buttonStyle(StartButton(height: 32)).keyboardShortcut(.defaultAction) }.padding(.top, 8)
        }
        .padding(.top, 18).padding(.horizontal, 18).padding(.bottom, 14)
        .frame(width: 300)
        .background(Look.ground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.primary.opacity(0.09), lineWidth: 1))
        .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
        .padding(24)
        .opacity(shown ? 1 : 0).offset(y: shown ? 0 : -8).scaleEffect(shown ? 1 : 0.97, anchor: .top)
        .onAppear { withAnimation(FirstStart.reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.75)) { shown = true } }
    }

    /// Names the folders that were allowed: «in Desktop and Downloads», «auf dem Schreibtisch oder in Downloads».
    private func body(_ f: [URL]) -> String {
        let english = t.lang == .english
        let parts = f.map { u -> String in
            if english { return t.folder(u) }
            return u.lastPathComponent == "Desktop" ? "auf dem Schreibtisch" : "in \(t.folder(u))"
        }
        let joined = parts.count < 2 ? parts.joined() : parts.dropLast().joined(separator: ", ") + (english ? " or " : " oder ") + parts.last!
        return english ? "Rename any file in \(joined). What changed, and Undo, you find here."
                       : "Benenne eine Datei \(joined) um. Was sich geändert hat und Rückgängig findest du hier."
    }
}
