import AppKit
import RewarpCore
import SwiftUI
import Translation

/// The small card under the menu bar: picture, name, and the ending that turns into the new one.
struct CapsuleRow: View {
    let item: Item
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Thumb(image: item.thumb, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) {
                    Text(verbatim: item.stem).font(Font(Look.font)).lineLimit(1).truncationMode(.middle)
                    Ending(old: item.oldEnding, new: item.newEnding, progress: item.shown)
                }
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.9).monospacedDigit()
                    .contentTransition(.identity).transaction { $0.animation = nil }       // never two texts on top of each other
            }
            Spacer(minLength: 8)
            ZStack { action }.transaction { $0.animation = nil }
        }
        .padding(10).padding(.trailing, 4)
        .frame(width: CapsuleStack.width, height: 64)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Look.ground).shadow(color: .black.opacity(0.16), radius: 14, y: 5)
        }
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.06)))
    }

    private var detail: String {
        switch item.state {
        case .waiting: return String(localized: "Starting")
        case .converting(let p): return p > 0.02 ? String(localized: "Converting, \(min(99, Int(p * 100))) %") : String(localized: "Converting")
        case .done(let r): return Words.done(r)
        case .restored: return String(localized: "Original is back")
        case .failed(let e): return item.downloading ? String(localized: "Loading it from Apple…") : Words.failed(e, to: item.to)
        case .cancelled: return String(localized: "Cancelled")
        }
    }

    @ViewBuilder private var action: some View {
        switch item.state {
        case .waiting, .converting: Button("Cancel") { Model.shared.cancel(item) }.buttonStyle(PillButton())
        case .done(let r): Button("Undo") { Model.shared.undo(r) }.buttonStyle(PillButton())
        case .failed(let e):
            if item.downloading { ProgressView().controlSize(.small) }
            else if case .needsSpeech = e { download }
            else if case .needsLanguage = e { download }
            else if e != .changedMeanwhile, e != .originalGone { Button("Name back") { Model.shared.nameBack(item) }.buttonStyle(PillButton()) }
        case .restored, .cancelled: EmptyView()
        }
    }
}

extension CapsuleRow {
    /// Asked, never done by itself: Apple's model comes only after a click. «Not now» names the file back.
    fileprivate var download: some View {
        HStack(spacing: 6) {
            Button("Not now") { Model.shared.nameBack(item) }.buttonStyle(PillButton())
            Button("Download") { Model.shared.download(item) }.buttonStyle(PillButton())
        }
    }
}

struct CapsuleStack: View {
    static let width: CGFloat = 372
    static let margin: CGFloat = 24
    let model: Model

    var body: some View {
        VStack(spacing: 8) {
            ForEach(model.items.prefix(3)) { i in
                CapsuleRow(item: i).transition(.asymmetric(insertion: .offset(y: -22).combined(with: .opacity).combined(with: .scale(scale: 0.94, anchor: .top)),
                                                           removal: .offset(y: -10).combined(with: .opacity)))
            }
            if model.items.count > 3 {
                Text("\(model.items.count - 3) more").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).frame(height: 28).background(Look.ground, in: Capsule())
            }
        }
        .onHover { model.hovering = $0 }
        .modifier(LanguageLoader(model: model))
        .padding(.horizontal, Self.margin).padding(.top, 8)
        .frame(width: Self.width + 2 * Self.margin, height: 290, alignment: .top)
    }
}

/// Never takes the keyboard: the person is in Finder and stays there. Empty parts let clicks through.
@MainActor final class CapsulePanel {
    private let panel: NSPanel
    private weak var icon: NSStatusBarButton?

    init(icon: NSStatusBarButton?) {
        self.icon = icon
        panel = NSPanel(contentRect: .init(x: 0, y: 0, width: CapsuleStack.width + 2 * CapsuleStack.margin, height: 290), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: CapsuleStack(model: .shared))
    }

    func refresh() {
        if Model.shared.popupShown { panel.orderOut(nil); return }
        if Model.shared.items.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in if Model.shared.items.isEmpty { panel.orderOut(nil) } }
        } else if !panel.isVisible {
            place()
            panel.orderFrontRegardless()
        }
    }

    /// Right under the icon; top right corner of the screen when the icon is hidden (full menu bar, notch, full screen).
    private func place() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        var x = screen.visibleFrame.maxX - panel.frame.width
        if let icon, let w = icon.window, screen.frame.intersects(w.frame) { x = min(x, w.frame.midX - panel.frame.width / 2) }
        panel.setFrameOrigin(NSPoint(x: max(screen.visibleFrame.minX, x), y: screen.visibleFrame.maxY - panel.frame.height))
    }
}

/// macOS loads translation languages only through its own sheet, which needs a view to sit on: this one.
private struct LanguageLoader: ViewModifier {
    let model: Model
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.translationTask(model.languageAsk.map { TranslationSession.Configuration(source: Locale.Language(identifier: $0.from), target: Locale.Language(identifier: $0.to)) }) { session in
                guard let ask = model.languageAsk else { return }
                do { try await session.prepareTranslation(); model.retry(ask.item) } catch { ask.item.state = .failed(.cantTranslate) }
                model.languageAsk = nil
            }
        } else { content }
    }
}
