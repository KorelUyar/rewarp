import AppKit
import SwiftUI

/// Colours and sizes of the app. One signal colour: the blue of a selected file name, because that is what the app is about.
enum Look {
    static let blue = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(srgbRed: 0.20, green: 0.52, blue: 1, alpha: 1) : NSColor(srgbRed: 0.04, green: 0.40, blue: 0.94, alpha: 1) })
    static let ground = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(srgbRed: 0.145, green: 0.145, blue: 0.15, alpha: 1) : .white })
    static let fill = Color.primary.opacity(0.07)
    static let fillHover = Color.primary.opacity(0.12)
    static let font = NSFont.systemFont(ofSize: 15, weight: .semibold)
    /// The blue at 8 % (dark 12 %), and the stronger one at the sweep's edge.
    static let tint = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(srgbRed: 0.20, green: 0.52, blue: 1, alpha: 0.12) : NSColor(srgbRed: 0.04, green: 0.40, blue: 0.94, alpha: 0.08) })
    static let tintStrong = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(srgbRed: 0.20, green: 0.52, blue: 1, alpha: 0.20) : NSColor(srgbRed: 0.04, green: 0.40, blue: 0.94, alpha: 0.14) })
    static let card = Color(nsColor: NSColor(name: nil) { $0.isDark ? NSColor(srgbRed: 0.173, green: 0.173, blue: 0.18, alpha: 1) : .white })
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// The springs of the first start.
    /// One text for another: the old one is gone in 90 ms, then the new one comes in. Never both at once.
    static let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.09)), removal: .opacity.animation(.easeOut(duration: 0.09)))
    static var move: Animation { reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.45, dampingFraction: 0.82) }
    static var pop: Animation { reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 0.6) }
    static func ease(_ d: Double) -> Animation { reduceMotion ? .linear(duration: 0.01) : .timingCurve(0.22, 1, 0.36, 1, duration: d) }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// The ending of a file name being overwritten. The old ending stays whole and the blue sweeps over it as the progress.
/// The new ending takes its place in one step at the very end, so every frame in between reads as one name.
struct Ending: View, Animatable {
    var old: String
    var new: String
    var progress: Double
    var font = Look.font

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private func width(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) + 10 }

    var body: some View {
        let p = min(1, max(0, progress)), turn = 0.97
        let there = p >= turn, text = there ? new : old
        // After the turn the box only ever shrinks to the new ending: text is never cut off.
        let w = there ? width(new) + max(0, width(old) - width(new)) * (1 - p) / (1 - turn) : width(old)
        let edge = there ? w : w * p / turn
        let h = ceil(font.ascender - font.descender) + 5
        ZStack(alignment: .leading) {
            Look.fill
            Look.blue.frame(width: edge)
            label(text, .primary, w).mask(alignment: .leading) { HStack(spacing: 0) { Color.clear.frame(width: edge); Color.black } }
            label(text, .white, w).mask(alignment: .leading) { Color.black.frame(width: edge) }
        }
        .frame(width: w, height: h, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(p < 1 ? Text("\(old) becomes \(new)") : Text(new))
    }

    private func label(_ s: String, _ c: Color, _ w: CGFloat) -> some View {
        Text(verbatim: s).font(Font(font)).foregroundStyle(c).fixedSize().padding(.horizontal, 5).frame(width: w, alignment: .leading)
    }
}

struct PillButton: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 12).frame(height: 28)
            .background(hover || configuration.isPressed ? Look.fillHover : Look.fill, in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .onHover { hover = $0 }
    }
}

/// The picture of a file: itself if it has one, else what Finder would show.
struct Thumb: View {
    let image: NSImage?
    var size: CGFloat = 40
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) } else { Look.fill }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .accessibilityHidden(true)
    }
}
