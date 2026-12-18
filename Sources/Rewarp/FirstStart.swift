import AppKit
import AVFoundation
import RewarpCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// The first start, path A «From the blue»:
/// a blue tile that folds into the icon, a real rename of a sample photo, the folders, then into the menu bar.
@MainActor @Observable final class FirstStart {
    enum Step: Int { case welcome, tryIt, folders, full }

    var step = Step.welcome
    /// The language of this window. Switching it is live here; the rest of the app follows on its next start.
    var lang = AppLanguage.current
    var t: Tr { Tr(lang: lang) }
    /// Welcome: the text, language button and footer are there (the blue phase is over).
    var settled = false
    let trial = Trial()

    var picked = Set(Prefs.standard)
    var answers: [URL: Bool] = [:]
    var asking = false
    var finderQuiet = true
    var login = true
    /// The window is going away (fade + shrink before the flight).
    var leaving = false

    /// Set by the window: what happens after the folders.
    var finish: ([URL]) -> Void = { _ in }
    var close: () -> Void = {}

    /// Dev, for recordings: `REWARP_DEMO_AUTOPLAY=1` presses the buttons at a person's pace (only with REWARP_DEMO_HOME).
    /// Only in a build made with `REWARP_DEV=1 scripts/build-app.sh`: test and release builds don't contain it.
    #if REWARP_DEV
    static let autoplay = Prefs.demoHome != nil && ProcessInfo.processInfo.environment["REWARP_DEMO_AUTOPLAY"] != nil
    #else
    static let autoplay = false
    #endif

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var stem: String { lang == .german ? "ferien" : "holiday" }

    func go(_ s: Step) {
        if Self.reduceMotion { withAnimation(.easeInOut(duration: 0.15)) { step = s } } else { withAnimation { step = s } }
    }

    func switchLanguage() {
        lang = lang == .english ? .german : .english
        if trial.conversions == 0, trial.state == .ready { trial.prepare(stem: stem) }
    }

    var allowed: [URL] { Prefs.standard.filter { answers[$0] == true } }

    /// Asks macOS for each chosen folder, one after the other: reading a protected folder brings up its dialog.
    func ask() async {
        asking = true
        answers = answers.filter { picked.contains($0.key) && $0.value }
        for f in Prefs.standard where picked.contains(f) && answers[f] != true {
            let path = f.path
            let ok = await Task.detached { (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil }.value
            withAnimation(.easeOut(duration: 0.3)) { answers[f] = ok }
        }
        asking = false
        guard !allowed.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(500))
        apply()
        finish(allowed)
    }

    private func apply() {
        let p = Prefs.shared
        p.folders = allowed
        if Prefs.demoHome == nil {          // a dev run changes nothing of this Mac's
            FinderWarning.set(!finderQuiet)
            if login { try? SMAppService.mainApp.register() }
        }
        if lang != AppLanguage.current { AppLanguage.store(lang) }
        p.setupDone = true
        Model.shared.start()
        trial.finish()
    }

    static func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
    }
}

/// Text in the window's own language, so the language button works without a restart. Keys are the English text.
struct Tr {
    let lang: AppLanguage
    private static var bundles: [AppLanguage: Bundle] = [:]
    private var bundle: Bundle {
        if let b = Self.bundles[lang] { return b }
        let b = Bundle.main.path(forResource: lang.rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        Self.bundles[lang] = b
        return b
    }
    func callAsFunction(_ key: String, _ args: CVarArg...) -> String {
        let s = bundle.localizedString(forKey: key, value: key, table: nil)
        return args.isEmpty ? s : String(format: s, locale: Locale(identifier: lang.rawValue), arguments: args)
    }
    /// A folder's name as Finder shows it in this language.
    func folder(_ u: URL) -> String { self(u.lastPathComponent) }
}

enum Curve {
    static let out = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.52)
    static func out(_ d: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: d) }
}

// MARK: - The window's content

struct FirstStartView: View {
    @Bindable var fs: FirstStart

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                switch fs.step {
                case .welcome: WelcomeStep(fs: fs).transition(step)
                case .tryIt: TryStep(fs: fs).transition(step)
                case .folders: FoldersStep(fs: fs).transition(step)
                case .full: FullStep(fs: fs).transition(step)
                }
            }
            .frame(width: 640, height: 580, alignment: .top)
            footer
            language
        }
        .frame(width: 640, height: 580)
        .background(Look.ground)
        .environment(\.locale, Locale(identifier: fs.lang.rawValue))
        .scaleEffect(fs.leaving ? 0.94 : 1)
        .ignoresSafeArea()
    }

    private var step: AnyTransition {
        if FirstStart.reduceMotion { return .opacity.animation(.easeInOut(duration: 0.15)) }
        return .asymmetric(insertion: .offset(x: 48).combined(with: .opacity).animation(Curve.out.delay(0.2)),
                           removal: .offset(x: -40).combined(with: .opacity).animation(.easeIn(duration: 0.22)))
    }

    private var language: some View {
        HStack {
            Spacer()
            Button(fs.lang.name) { fs.switchLanguage() }
                .buttonStyle(QuietButton(height: 26, padding: 10, size: 12.5, radius: 13, white: fs.step == .welcome && !fs.settled))
                .padding(.top, 12).padding(.trailing, 16)
        }
    }

    private var footer: some View {
        VStack {
            Spacer()
            // On a step change the footer swaps at the midpoint: the old labels go in 100 ms, the new come in 150.
            let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.15).delay(0.1)), removal: .opacity.animation(.easeIn(duration: 0.1)))
            HStack(spacing: 10) {
                ZStack { if fs.step != .full { Dots(at: min(2, fs.step.rawValue)).id(fs.step).transition(swap) } }
                Spacer()
                ZStack { HStack(spacing: 10) { buttons }.id(fs.step).transition(swap) }
            }
            .padding(.horizontal, 28).frame(height: 84)
            .opacity(fs.step == .welcome && !fs.settled ? 0 : 1)
        }
    }

    @ViewBuilder private var buttons: some View {
        let t = fs.t
        switch fs.step {
        case .welcome:
            Button(t("Show me")) { fs.go(.tryIt) }.buttonStyle(StartButton()).keyboardShortcut(.defaultAction)
        case .tryIt:
            Button(t("Skip")) { fs.go(.folders) }.buttonStyle(QuietButton())
            Button(t("Continue")) { fs.go(.folders) }.buttonStyle(StartButton()).disabled(fs.trial.conversions == 0)
        case .folders:
            if !fs.answers.isEmpty, fs.allowed.isEmpty, !fs.asking {
                Button(t("Open Settings")) { FirstStart.openPrivacy() }.buttonStyle(StartButton())
            } else {
                Button(t("Start")) { Task { await fs.ask() } }.buttonStyle(StartButton()).keyboardShortcut(.defaultAction)
                    .disabled(fs.picked.isEmpty || fs.asking)
            }
        case .full:
            Button(t("Done")) { fs.close() }.buttonStyle(StartButton()).keyboardShortcut(.defaultAction)
        }
    }
}

struct Dots: View {
    let at: Int
    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<3) { i in
                Capsule().fill(i == at ? Color.primary : Color.primary.opacity(0.09)).frame(width: i == at ? 20 : 7, height: 7)
            }
        }
        .animation(Curve.out(0.35), value: at)
        .accessibilityElement().accessibilityLabel(Text(verbatim: "\(at + 1) / 3"))
    }
}

struct StartButton: ButtonStyle {
    var height: CGFloat = 40
    @Environment(\.isEnabled) private var on
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: height < 40 ? 13.5 : 14.5, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, height < 40 ? 16 : 22).frame(height: height)
            .background(Look.blue, in: Capsule())
            .opacity(on ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(Capsule())
    }
}

struct QuietButton: ButtonStyle {
    var height: CGFloat = 40, padding: CGFloat = 16, size: CGFloat = 14, radius: CGFloat? = nil, white = false
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: size, weight: .medium))
            .foregroundStyle(white ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            .padding(.horizontal, padding).frame(height: height)
            .background(hover || configuration.isPressed ? (white ? Color.white.opacity(0.15) : Look.fill) : .clear,
                        in: RoundedRectangle(cornerRadius: radius ?? height / 2, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.3), value: white)
    }
}

private struct Titles: View {
    let title: String, sub: String
    var size: CGFloat = 30
    var body: some View {
        // A new text waits until the old one is gone: two centred lines on top of each other read as a smudge.
        let swap = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.15)), removal: .opacity.animation(.easeIn(duration: 0.15)))
        VStack(spacing: 10) {
            ZStack {
                Text(verbatim: title).font(.system(size: size, weight: .bold)).tracking(size == 40 ? -1.2 : -0.66)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .id(title).transition(swap)
            }
            ZStack {
                Text(verbatim: sub).font(.system(size: 15)).foregroundStyle(.secondary).lineSpacing(5)
                    .multilineTextAlignment(.center).frame(maxWidth: 450).fixedSize(horizontal: false, vertical: true)
                    .id(sub).transition(swap)
            }
        }
        .padding(.horizontal, 56)
    }
}

// MARK: - 1 Welcome

struct WelcomeStep: View {
    @Bindable var fs: FirstStart
    @State private var k = 0.0          // the fold, driven by a spring
    @State private var r = 0.0          // the corner, in the first 480 ms of the fold
    @State private var icon = false
    @State private var text = false
    @State private var playing = false
    @State private var timeline: Task<Void, Never>?
    @FocusState private var focus: Bool

    private let tile: CGFloat = 720

    var body: some View {
        let scale = 1 + (140 / tile - 1) * k
        ZStack(alignment: .top) {
            ZStack {
                LinearGradient(colors: [Color(red: 0x3D / 255, green: 0xA8 / 255, blue: 1), Color(red: 0, green: 0x5C / 255, blue: 0xEC / 255)], startPoint: .top, endPoint: .bottom)
                if !FirstStart.reduceMotion { RibbonVideo(playing: playing).allowsHitTesting(false) }
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                    .frame(width: tile * 1.242, height: tile * 1.242).opacity(icon ? 1 : 0)
            }
            .frame(width: tile, height: tile)
            .clipShape(RoundedRectangle(cornerRadius: 0.2237 * tile * r, style: .continuous))
            .scaleEffect(scale)
            .position(x: 320, y: 290 + (154 - 290) * k)
            .accessibilityHidden(true)

            Titles(title: fs.t("Rename it. It converts."), sub: fs.t("Change %@.heic to %@.jpg in Finder, and the file really becomes a JPEG.", fs.stem, fs.stem), size: 40)
                .padding(.top, 268)
                .opacity(text ? 1 : 0).offset(y: text ? 0 : 14)
        }
        .frame(width: 640, height: 580)
        .contentShape(Rectangle())
        .onTapGesture { if !fs.settled { skip() } }
        .focusable().focused($focus).focusEffectDisabled()
        .onKeyPress(.return) {
            if fs.settled { fs.go(.tryIt) } else { skip() }
            return .handled
        }
        .onAppear {
            focus = true
            fs.trial.prepare(stem: fs.stem)
            if FirstStart.reduceMotion || fs.settled { end(fade: 0.2); return }
            timeline = Task { await run() }
        }
        .onDisappear { timeline?.cancel() }
    }

    private func at(_ ms: Int, from start: ContinuousClock.Instant) async -> Bool {
        try? await Task.sleep(until: start + .milliseconds(ms), clock: .continuous)
        return !Task.isCancelled
    }

    private func run() async {
        let start = ContinuousClock.now
        guard await at(250, from: start) else { return }
        playing = true
        guard await at(1770, from: start) else { return }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { k = 1 }
        withAnimation(.easeOut(duration: 0.48)) { r = 1 }
        guard await at(2290, from: start) else { return }
        withAnimation(.easeOut(duration: 0.5)) { fs.settled = true }
        withAnimation(.easeOut(duration: 0.5)) { text = true }
        guard await at(2620, from: start) else { return }
        withAnimation(.linear(duration: 0.3)) { icon = true }
        if FirstStart.autoplay, await at(4300, from: start) { fs.go(.tryIt) }
    }

    /// A click or Return during the animation: straight to the end.
    private func skip() { timeline?.cancel(); end(fade: 0.2) }

    private func end(fade: Double) {
        withAnimation(.easeOut(duration: fade)) { k = 1; r = 1; icon = true; text = true; fs.settled = true }
    }
}

/// The ribbon: HEVC with alpha, played once over the blue.
struct RibbonVideo: NSViewRepresentable {
    var playing: Bool

    final class V: NSView {
        let player: AVPlayer? = Bundle.main.url(forResource: "ribbon-welcome", withExtension: "mov").map { AVPlayer(url: $0) }
        let layerP = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerP.player = player
            layerP.videoGravity = .resizeAspectFill
            layerP.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            layerP.backgroundColor = .clear
            player?.isMuted = true
            player?.actionAtItemEnd = .pause
            layer?.addSublayer(layerP)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); CATransaction.begin(); CATransaction.setDisableActions(true); layerP.frame = bounds; CATransaction.commit() }
    }

    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { if playing, v.player?.rate == 0, v.player?.currentTime() == .zero { v.player?.play() } }
}

// MARK: - 2 Try it right here

struct TryStep: View {
    @Bindable var fs: FirstStart
    @State private var typed: String?           // nil: the old ending is selected
    @State private var target: String?          // the ending being converted to
    @State private var sweep = 0.0
    @State private var shake = 0.0
    @State private var capsule = false
    @State private var flash = false
    @State private var band = -1.0
    @State private var helper = false
    @State private var activity = 0
    @State private var restored = false
    @FocusState private var focus: Bool

    private var trial: Trial { fs.trial }
    private var t: Tr { fs.t }
    /// The window shows a conversion only once its sweep has finished, even if the file was quicker.
    private var finished: Bool { trial.state == .done && target == nil }
    private var shownDone: Bool { trial.conversions > 1 || (trial.conversions == 1 && (target == nil)) }
    private var busy: Bool { if case .converting = trial.state { return true }; return target != nil && trial.state != .done }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Titles(title: shownDone ? t("That is the whole app.") : t("Try it right here."),
                       sub: shownDone ? t("In Finder it works the same way. Undo is always one click away.") : t("The ending is already selected. Type a new one."))
                    .animation(.easeInOut(duration: 0.3), value: shownDone)
                photo.padding(.top, 26)
                name.padding(.top, 14)
                kind.padding(.top, 2)
                keys.padding(.top, 14).opacity(typed == nil && target == nil && trial.conversions == 0 ? 1 : 0)
            }
            .padding(.top, 58)
            VStack {
                Spacer()
                ZStack {
                    if capsule { capsuleView.transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25)).combined(with: .offset(y: 10)).combined(with: .scale(scale: 0.96)),
                                                                   removal: .opacity.animation(.easeOut(duration: 0.25)))) }
                    else if helper { Button(t("Do it for me")) { Task { await doIt() } }.buttonStyle(QuietButton()).transition(.opacity.animation(.easeIn(duration: 0.4))) }
                }
                .frame(height: 56).padding(.bottom, 92 - 0)
            }
        }
        .frame(width: 640, height: 580)
        .focusable().focused($focus).focusEffectDisabled()
        .onKeyPress(phases: .down) { key($0) }
        .onAppear { focus = true; if trial.state == .failed || trial.picture == nil { trial.prepare(stem: fs.stem) } }
        .task {
            guard FirstStart.autoplay else { return }
            try? await Task.sleep(for: .milliseconds(1700)); await doIt()
            try? await Task.sleep(for: .milliseconds(2800)); fs.go(.folders)
        }
        .task(id: activity) {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled, trial.conversions == 0, typed == nil, target == nil { helper = true }
        }
    }

    // MARK: parts

    private var photo: some View {
        ZStack {
            if let p = trial.picture { Image(nsImage: p).resizable().aspectRatio(contentMode: .fill) } else { Look.fill }
            GeometryReader { g in
                LinearGradient(colors: [.clear, .white.opacity(0.65), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.45).offset(x: g.size.width * band).opacity(band > -1 && band < 1.2 ? 1 : 0)
            }
        }
        .frame(width: 282, height: 188)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 13, y: 10).padding(-8).padding(8)
        .accessibilityLabel(Text(verbatim: "\(trial.stem).\(trial.ending)"))
    }

    private var font: NSFont { .systemFont(ofSize: 17, weight: .semibold) }

    private var name: some View {
        HStack(spacing: 1) {
            Text(verbatim: trial.stem).font(Font(font))
            Group {
                if let typed {
                    HStack(spacing: 0) {
                        Text(verbatim: "." + typed).font(Font(font))
                        Caret()
                    }
                    .padding(.horizontal, 5).frame(height: ceil(font.ascender - font.descender) + 5)
                    .background(Look.blue.opacity(0.22), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Look.blue, lineWidth: 2))
                } else if let target {
                    Ending(old: ".heic", new: "." + target, progress: sweep, font: font)
                } else {
                    Ending(old: "." + trial.ending, new: "." + trial.ending, progress: 1, font: font)
                }
            }
            .modifier(Shake(amount: shake))
        }
        .frame(height: 30)
    }

    private var kind: some View {
        Text(verbatim: "\(finished ? trial.kind : heicKind) · \(Words.size(finished ? trial.after : trial.before))")
            .font(.system(size: 13, weight: flash ? .semibold : .regular)).monospacedDigit()
            .foregroundStyle(flash ? AnyShapeStyle(Look.blue) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(flash ? Look.blue.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentTransition(.identity)
    }

    private var heicKind: String { UTType(filenameExtension: "heic")?.localizedDescription ?? "HEIC" }

    private var keys: some View {
        HStack(spacing: 5) {
            Text(verbatim: t("Type")).font(.system(size: 13)).foregroundStyle(.secondary)
            ForEach(["j", "p", "g", "⏎"], id: \.self) { k in
                Text(verbatim: k).font(.system(size: 12, weight: .semibold)).frame(minWidth: 24).frame(height: 22).padding(.horizontal, 2)
                    .background(Look.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
        .accessibilityElement().accessibilityLabel(Text(verbatim: t("Type") + " jpg"))
    }

    private var status: String {
        if restored { return t("Original is back") }
        switch trial.state {
        case .converting(let p): return t("Converting, %d %%", min(99, Int(p * 100)))
        case .done: return t("%@, now %@", Words.size(trial.before), Words.size(trial.after))
        default: return t("Converting, %d %%", 0)
        }
    }

    private var capsuleView: some View {
        HStack(spacing: 12) {
            Thumb(image: trial.picture, size: 40).clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(trial.stem).\(target ?? trial.ending)").font(.system(size: 14, weight: .semibold))
                Text(verbatim: status).font(.system(size: 12.5)).foregroundStyle(.secondary).monospacedDigit().contentTransition(.identity)
            }
            Spacer(minLength: 16)
            Button(t("Undo")) { undo() }.buttonStyle(UndoPill()).disabled(trial.state != .done || restored).opacity(trial.state == .done && !restored ? 1 : 0.4)
        }
        .padding(.leading, 8).padding(.trailing, 8)
        .frame(height: 56).fixedSize()
        .background(Look.ground, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.09), lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 15, y: 10)
    }

    // MARK: typing

    private func key(_ k: KeyPress) -> KeyPress.Result {
        activity += 1
        if busy { return .handled }
        switch k.key {
        case .return:
            if typed != nil { Task { await commit() } } else if trial.conversions > 0 { fs.go(.folders) }
            return .handled
        case .escape:
            typed = nil; return .handled
        case .delete, .deleteForward:
            if let s = typed { typed = s.isEmpty ? nil : String(s.dropLast()) }
            return .handled
        default:
            let c = k.characters.lowercased().filter { $0.isLetter || $0.isNumber }
            guard !c.isEmpty, k.modifiers.subtracting(.shift).isEmpty else { return .ignored }
            type(c)
            return .handled
        }
    }

    private func type(_ c: String) {
        helper = false; restored = false
        if typed == nil, trial.state == .done { capsuleHide() }
        typed = String(((typed ?? "") + c).prefix(6))
    }

    private func commit() async {
        guard let e = typed?.lowercased() else { return }
        guard trial.accepts(e), let f = Format(ext: e), f != .heic || trial.ending != "heic" else {
            withAnimation(.linear(duration: 0.3)) { shake = 1 }
            try? await Task.sleep(for: .milliseconds(300))
            shake = 0; typed = nil
            return
        }
        typed = nil; target = f.rawValue; sweep = 0; restored = false
        if trial.ending != "heic" { trial.undo() }
        withAnimation(.easeOut(duration: 0.25)) { capsule = true }
        let start = ContinuousClock.now
        withAnimation(.linear(duration: 1.0)) { sweep = 0.9 }
        let ok = await trial.convert(to: f.rawValue)
        try? await Task.sleep(until: start + .milliseconds(1000), clock: .continuous)
        guard ok else { target = nil; capsuleHide(); return }
        withAnimation(.linear(duration: 0.1)) { sweep = 1 }
        try? await Task.sleep(for: .milliseconds(100))
        target = nil
        band = -0.5
        withAnimation(.easeInOut(duration: 0.9)) { band = 1.2 }
        withAnimation(.easeOut(duration: 0.2)) { flash = true }
        try? await Task.sleep(for: .milliseconds(2200))
        withAnimation(.easeOut(duration: 0.6)) { flash = false }
    }

    private func undo() {
        trial.undo()
        restored = true
        Task {
            try? await Task.sleep(for: .milliseconds(1600))
            if restored { capsuleHide() }
        }
    }

    private func capsuleHide() { withAnimation(.easeOut(duration: 0.25)) { capsule = false } }

    /// «Do it for me»: types jpg the way a person would, then Return.
    private func doIt() async {
        helper = false
        for c in ["j", "p", "g"] { type(c); try? await Task.sleep(for: .milliseconds(170)) }
        try? await Task.sleep(for: .milliseconds(380))
        await commit()
    }
}

private struct Caret: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { c in
            let on = Int(c.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
            Rectangle().fill(Look.blue).frame(width: 1.5, height: 19).opacity(on ? 1 : 0)
        }
        .padding(.leading, 1)
    }
}

/// x 0 → 6 → −6 → 4 → 0 as `amount` runs 0 → 1.
private struct Shake: GeometryEffect {
    var amount: Double
    var animatableData: Double { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let keys: [Double] = [0, 6, -6, 4, 0], p = min(1, max(0, amount)) * 4, i = min(3, Int(p))
        return ProjectionTransform(CGAffineTransform(translationX: keys[i] + (keys[i + 1] - keys[i]) * (p - Double(i)), y: 0))
    }
}

private struct UndoPill: ButtonStyle {
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13.5, weight: .semibold)).padding(.horizontal, 16).frame(height: 40)
            .background(hover || configuration.isPressed ? Look.fillHover : Look.fill, in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1).contentShape(Capsule()).onHover { hover = $0 }
    }
}

// MARK: - 3 Where should it work?

struct FoldersStep: View {
    @Bindable var fs: FirstStart

    var body: some View {
        let t = fs.t
        VStack(spacing: 0) {
            Titles(title: t("Where should it work?"),
                   sub: !fs.answers.isEmpty && fs.allowed.isEmpty && !fs.asking ? t("Rewarp needs one folder. You can allow it in Settings.") : t("macOS asks you once for each folder. Your files never leave this Mac."))
                .animation(.easeInOut(duration: 0.3), value: fs.allowed.isEmpty)
            HStack(spacing: 14) { ForEach(Prefs.standard, id: \.self) { tile($0) } }.padding(.top, 28)
            VStack(spacing: 0) {
                option(t("Rename without Finder asking"), t("Finder normally checks each time you change an ending."), $fs.finderQuiet)
                Rectangle().fill(.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 16)
                option(t("Open at login"), nil, $fs.login)
            }
            .frame(width: 496)
            .background(Look.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.top, 18)
            .disabled(fs.asking)
        }
        .padding(.top, 58)
        .frame(width: 640, height: 580, alignment: .top)
        .task {
            guard FirstStart.autoplay else { return }
            try? await Task.sleep(for: .milliseconds(2000)); await fs.ask()
        }
    }

    private func tile(_ f: URL) -> some View {
        let on = fs.picked.contains(f), answer = fs.answers[f]
        return Button {
            if on { fs.picked.remove(f) } else { fs.picked.insert(f) }
        } label: {
            VStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 64, height: 64)
                Text(verbatim: fs.t.folder(f)).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary)
                if let answer {
                    VStack(spacing: 2) {
                        Text(verbatim: answer ? fs.t("Allowed") : fs.t("Not allowed")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                        if !answer { Button(fs.t("Open Settings")) { FirstStart.openPrivacy() }.buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Look.blue) }
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: 156, height: 138)
            .background(on ? Look.blue.opacity(0.10) : Look.fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? Look.blue : .clear, lineWidth: 2))
            .overlay(alignment: .topTrailing) {
                ZStack {
                    if on { Circle().fill(Look.blue); Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
                    else { Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1.5) }
                }
                .frame(width: 22, height: 22).padding(10)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(Press())
        .disabled(fs.asking)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func option(_ title: String, _ sub: String?, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(.system(size: 14, weight: .medium))
                if let sub { Text(verbatim: sub).font(.system(size: 12.5)).foregroundStyle(.secondary) }
            }
            Spacer()
            Toggle("", isOn: on).toggleStyle(.switch).controlSize(.small).tint(Look.blue).labelsHidden().accessibilityLabel(Text(verbatim: title))
        }
        .padding(.leading, 16).padding(.trailing, 14).frame(minHeight: 52)
    }
}

private struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - The menu bar is full

struct FullStep: View {
    @Bindable var fs: FirstStart
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 140 * 1.242, height: 140 * 1.242).frame(width: 140, height: 140)
                .padding(.top, 84).accessibilityHidden(true)
            Titles(title: fs.t("You're all set."), sub: fs.t("Rewarp runs in the menu bar, but your menu bar is full right now. Hold ⌘ and drag other icons out of it, or open Rewarp again to see this window."))
                .padding(.top, 44)
        }
        .frame(width: 640, height: 580, alignment: .top)
    }
}
