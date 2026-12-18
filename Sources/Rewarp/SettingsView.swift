import AppKit
import ServiceManagement
import RewarpCore
import SwiftUI

/// Four panes behind a toolbar of four tabs. Every change counts at once; there is nothing to save.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general, folders, originals, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return String(localized: "General")
            case .folders: return String(localized: "Folders")
            case .originals: return String(localized: "Originals")
            case .about: return String(localized: "About")
            }
        }
        var icon: String {
            switch self {
            case .general: return "slider.horizontal.3"
            case .folders: return "folder"
            case .originals: return "arrow.uturn.backward.circle"
            case .about: return "info.circle"
            }
        }
    }

    @State private var pane: Pane
    @State private var shown: Pane
    @Namespace private var pill
    var setTitle: (String) -> Void

    init(start: Pane = .general, setTitle: @escaping (String) -> Void = { _ in }) {
        _pane = State(initialValue: start); _shown = State(initialValue: start); self.setTitle = setTitle
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Pane.allCases) { p in Tab(pane: p, selected: pane == p, pill: pill) { select(p) } }
            }
            .padding(.top, 34).padding(.bottom, 10)
            Group {
                switch shown {
                case .general: GeneralPane()
                case .folders: FoldersPane()
                case .originals: OriginalsPane()
                case .about: AboutPane()
                }
            }
            .id(shown)
            // The old pane is gone before the new one comes in: never two panes through each other.
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)).animation(.easeOut(duration: 0.22).delay(0.07)),
                                    removal: .opacity.animation(.easeOut(duration: 0.07))))
            .padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 28)
        }
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
        // One height for all panes (General is the tallest), so the window doesn't jump between them.
        .frame(minHeight: 492, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { setTitle(pane.title) }
        #if REWARP_DEV
        .onChange(of: DemoPane.shared.pane) { _, p in if let p { select(p) } }
        #endif
    }

    private func select(_ p: Pane) {
        guard p != pane else { return }
        withAnimation(Look.move) { pane = p }
        withAnimation(Look.ease(0.45)) { shown = p }
        // The title changes with the pane, not before it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { setTitle(p.title) }
    }
}

private struct Tab: View {
    let pane: SettingsView.Pane
    let selected: Bool
    let pill: Namespace.ID
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: pane.icon).font(.system(size: 17, weight: .regular)).frame(height: 22)
                Text(pane.title).font(.system(size: 11.5, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? AnyShapeStyle(Look.blue) : AnyShapeStyle(.secondary))
            .frame(width: 78, height: 48)
            .background {
                if selected { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Look.tint).matchedGeometryEffect(id: "pill", in: pill) }
                else if hover { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Look.fill.opacity(0.6)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Pieces

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 0) { content }
            .background(Look.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { if scheme == .light { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5) } }
    }
}

private struct Row<Control: View>: View {
    var icon: String? = nil
    var colour: Color = .gray
    let title: LocalizedStringKey
    var help: LocalizedStringKey? = nil
    var last = false
    @ViewBuilder var control: Control
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(colour, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if let help { Text(help).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 58)
            if !last { Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 0.5).padding(.leading, 16) }
        }
    }
}

private struct Label: View {
    let text: LocalizedStringKey
    var body: some View { Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
}

private struct SoftButton: View {
    let title: LocalizedStringKey
    var red = false
    var filled = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(filled ? AnyShapeStyle(.white) : red ? AnyShapeStyle(Color(nsColor: .systemRed)) : AnyShapeStyle(.primary))
                .padding(.horizontal, 12).frame(height: 26)
                .background(filled ? AnyShapeStyle(Color(nsColor: .systemRed)) : AnyShapeStyle(hover ? Look.fillHover : Look.fill), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

// MARK: - General

private struct GeneralPane: View {
    @Bindable var prefs = Prefs.shared
    @State private var warning = FinderWarning.isOn
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 8) {
                Label(text: "When you change an ending in Finder")
                HStack(spacing: 10) {
                    choice(on: !warning, title: "Just rename it", line: "Rewarp converts right away.") { rename }
                        .onTapGesture { FinderWarning.set(false); withAnimation(Look.pop) { warning = false } }
                    choice(on: warning, title: "Finder asks first", line: "The macOS question, every time.") { alert }
                        .onTapGesture { FinderWarning.set(true); withAnimation(Look.pop) { warning = true } }
                }
            }
            Card {
                Row(icon: "checkmark", colour: Color(nsColor: .systemGreen), title: "Only files I rename", help: "Files that other apps save keep their ending.") {
                    Toggle("", isOn: $prefs.finderOnly).toggleStyle(.switch).tint(Look.blue).labelsHidden()
                }
                Row(icon: "power", colour: Color(nsColor: .systemGray), title: "Open at login") {
                    Toggle("", isOn: Binding(get: { login }, set: { on in
                        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        login = SMAppService.mainApp.status == .enabled
                    })).toggleStyle(.switch).tint(Look.blue).labelsHidden()
                }
                Row(icon: "globe", colour: Color(nsColor: .systemIndigo), title: "Language", last: true) {
                    Picker("", selection: Binding(get: { AppLanguage.current }, set: { AppLanguage.select($0) })) {
                        ForEach(AppLanguage.allCases) { Text(verbatim: $0.name).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
    }

    private func choice<Art: View>(on: Bool, title: LocalizedStringKey, line: LocalizedStringKey, @ViewBuilder art: () -> Art) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            art().frame(maxWidth: .infinity).frame(height: 92).background(Look.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(line).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
        .padding(10)
        .background(Look.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(on ? Look.blue : Color(nsColor: .separatorColor), lineWidth: on ? 2.5 : 0.5)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine).accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private static let photo = Bundle.main.url(forResource: "holiday", withExtension: "heic").flatMap { NSImage(contentsOf: $0) }

    private var rename: some View {
        VStack(spacing: 6) {
            Thumb(image: Self.photo, size: 34).frame(width: 48, height: 34).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            NameChip(stem: "holiday", ending: ".jpg", size: 12)
        }
    }

    private var alert: some View {
        VStack(spacing: 6) {
            Text(verbatim: "Keep “.heic” or use “.jpg”?").font(.system(size: 10, weight: .semibold)).multilineTextAlignment(.center)
            HStack(spacing: 5) {
                Text(verbatim: "Keep").font(.system(size: 9.5)).padding(.horizontal, 8).frame(height: 16).background(Look.fill, in: RoundedRectangle(cornerRadius: 4))
                Text(verbatim: "Use .jpg").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 8).frame(height: 16).background(Look.blue, in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(10).frame(width: 140)
        .background(Look.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}

// MARK: - Folders

private struct FoldersPane: View {
    @Bindable var prefs = Prefs.shared
    let model = Model.shared
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rewarp converts files you rename in these folders. macOS asks you once for each one.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(prefs.folders, id: \.path) { f in
                    FolderTile(folder: f, closed: model.closed.contains(f)) { withAnimation(Look.move) { prefs.folders.removeAll { $0 == f } } }
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                AddTile(action: add)
            }
            Text("Files never leave this Mac.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func add() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
        p.prompt = String(localized: "Add")
        if p.runModal() == .OK {
            let new = p.urls.filter { u in !prefs.folders.contains { $0.path == u.path } }
            withAnimation(Look.pop) { prefs.folders += new }
        }
    }
}

private struct FolderTile: View {
    let folder: URL
    let closed: Bool
    let remove: () -> Void
    @State private var hover = false
    private let amber = Color(nsColor: .systemOrange)

    var body: some View {
        Button {
            if closed { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!) }
            else { NSWorkspace.shared.open(folder) }
        } label: {
            VStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: folder.path)).resizable().frame(width: 50, height: 50)
                Text(verbatim: FileManager.default.displayName(atPath: folder.path)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(closed ? "Allow access" : "Allowed").font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(closed ? amber : Color(nsColor: .systemGreen))
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity).frame(height: 118)
            .background(closed ? AnyShapeStyle(amber.opacity(0.12)) : AnyShapeStyle(Look.card), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if hover {
                Button(action: remove) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 20, height: 20).background(Color(nsColor: .windowBackgroundColor), in: Circle())
                        .overlay { Circle().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5) }
                }
                .buttonStyle(.plain).padding(6).help(Text("Stop watching this folder"))
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .onHover { h in withAnimation(Look.pop) { hover = h } }
    }
}

private struct AddTile: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 36, height: 36).background(hover ? Look.fillHover : Look.fill, in: Circle())
                Text("Add folder").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).frame(height: 118)
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), style: StrokeStyle(lineWidth: 1.5)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

// MARK: - Originals

private struct OriginalsPane: View {
    @Bindable var prefs = Prefs.shared
    let model = Model.shared
    @State private var asking = false
    @State private var ask: Task<Void, Never>?

    var body: some View {
        let kept = model.recent.filter { $0.merged == nil }
        VStack(spacing: 14) {
            Card {
                HStack(alignment: .center, spacing: 18) {
                    number
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(kept.count) originals kept").font(.system(size: 13, weight: .semibold))
                        Text("Undo brings each one back. They go away after the time below.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if model.storedBytes > 0 { bar(kept).padding(.top, 6) }
                    }
                }
                .padding(18)
            }
            VStack(spacing: 8) {
                Label(text: "Keep originals for")
                Segments(value: $prefs.keepDays)
            }
            Card {
                Row(title: "Show in Finder", help: "They sit in a folder only Rewarp uses.") {
                    SoftButton(title: "Show") { NSWorkspace.shared.open(Prefs.demoHome?.appendingPathComponent("originals") ?? Engine.defaultStore) }
                }
                Row(title: "Remove all now", help: "Undo stops working for these \(kept.count) files.", last: true) {
                    HStack(spacing: 6) {
                        if asking {
                            SoftButton(title: "Cancel") { stopAsking() }
                            SoftButton(title: "Remove \(kept.count) files", filled: true) { stopAsking(); model.removeAllOriginals() }
                        } else {
                            SoftButton(title: "Remove…", red: true) { startAsking() }.disabled(kept.isEmpty)
                        }
                    }
                }
            }
        }
    }

    private var number: some View {
        let parts = Words.size(model.storedBytes).split(separator: " ")
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(verbatim: String(parts.first ?? "0")).font(.system(size: 34, weight: .bold)).monospacedDigit()
            Text(verbatim: parts.dropFirst().joined(separator: " ")).font(.system(size: 17, weight: .medium)).foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    /// How the originals split into photos, videos and documents, by what they were before.
    private func bar(_ kept: [Record]) -> some View {
        let kinds: [(LocalizedStringKey, Color, Int64)] = [
            ("Photos", Look.blue, kept.filter { $0.from.kind == .image }.reduce(0) { $0 + $1.before }),
            ("Videos", Color(red: 0.373, green: 0.69, blue: 0.965), kept.filter { $0.from.kind == .video || $0.from.kind == .audio }.reduce(0) { $0 + $1.before }),
            ("Documents", Color.secondary.opacity(0.45), kept.filter { ![.image, .video, .audio].contains($0.from.kind) }.reduce(0) { $0 + $1.before }),
        ].filter { $0.2 > 0 }
        let total = max(1, kinds.reduce(0) { $0 + $1.2 })
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                HStack(spacing: 3) {
                    ForEach(kinds.indices, id: \.self) { i in
                        Capsule().fill(kinds[i].1).frame(width: max(4, (g.size.width - CGFloat(kinds.count - 1) * 3) * CGFloat(kinds[i].2) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 8)
            HStack(spacing: 12) {
                ForEach(kinds.indices, id: \.self) { i in
                    HStack(spacing: 4) { Circle().fill(kinds[i].1).frame(width: 6, height: 6); Text(kinds[i].0).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func startAsking() {
        withAnimation(Look.pop) { asking = true }
        ask = Task { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { withAnimation(Look.pop) { asking = false } } }
    }
    private func stopAsking() { ask?.cancel(); withAnimation(Look.pop) { asking = false } }
}

/// 7 days · 30 days · 90 days · Always, with a knob that slides.
private struct Segments: View {
    @Binding var value: Int?
    @Namespace private var knob
    @Environment(\.colorScheme) private var scheme
    private let options: [(Int?, LocalizedStringKey)] = [(7, "7 days"), (30, "30 days"), (90, "90 days"), (nil, "Always")]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { i in
                let on = options[i].0 == value
                Button { withAnimation(Look.move) { value = options[i].0 } } label: {
                    Text(options[i].1).font(.system(size: 12.5, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? .primary : .secondary)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(scheme == .dark ? Color(red: 0.282, green: 0.282, blue: 0.29) : .white)
                                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "knob", in: knob)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Look.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - About

private struct AboutPane: View {
    @Bindable var prefs = Prefs.shared
    let updater = Updater.shared
    @State private var playing = false
    /// The ribbon shows from the first frame (no icon before it) until it crossfades into the icon.
    @State private var ribbon = !Look.reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                ZStack {
                    Image(nsImage: NSApp.applicationIconImage).resizable().opacity(ribbon ? 0 : 1)
                    RibbonVideo(playing: playing).opacity(ribbon ? 1 : 0)
                        .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
                }
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                .padding(.bottom, 6)
                Text(verbatim: "Rewarp").font(.system(size: 22, weight: .bold))
                Text("Version \(Updater.version)").font(.system(size: 13)).foregroundStyle(.secondary)
                status.padding(.top, 4)
            }
            .padding(.top, 4)
            if Updater.repo != nil {
                Card {
                    Row(title: "Look for updates once a day") { Toggle("", isOn: $prefs.updates).toggleStyle(.switch).tint(Look.blue).labelsHidden() }
                    Row(title: "Look now", last: true) {
                        if updater.state == .checking { ProgressView().controlSize(.small) } else { SoftButton(title: "Look now") { updater.check() } }
                    }
                }
            }
            HStack(spacing: 16) {
                link("Show Welcome Again") { NotificationCenter.default.post(name: .rewarpShowWelcome, object: nil) }
                link("Licences") { if let u = Bundle.main.url(forResource: "Licenses", withExtension: "txt") { NSWorkspace.shared.open(u) } }
                if let repo = Updater.repo, let u = URL(string: "https://github.com/\(repo)") { link("Source on GitHub") { NSWorkspace.shared.open(u) } }
            }
            Text("Free. Made in Switzerland.").font(.system(size: 11.5)).foregroundStyle(.tertiary)
        }
        // Settings keep one height for every pane; About is the shortest, so it sits in the middle of it, not at the top.
        .frame(maxWidth: .infinity, minHeight: 360)
        .task {
            // The ribbon plays once each time the pane opens, then rests on the icon.
            guard !Look.reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(150))
            playing = true
            try? await Task.sleep(for: .seconds(1.8))           // the ribbon is 1.87 s: right at its end it crossfades into the icon, no hold
            withAnimation(.easeOut(duration: 0.2)) { ribbon = false }
        }
    }

    @ViewBuilder private var status: some View {
        if Updater.repo == nil {
            EmptyView()
        } else if let r = updater.latest {
            Button { updater.install() } label: {
                Text("Update to \(r.version)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 13).frame(height: 28).background(Look.blue, in: Capsule())
            }.buttonStyle(.plain).disabled(updater.state == .working)
        } else if case .failed(let why) = updater.state {
            Text(verbatim: why).font(.system(size: 12)).foregroundStyle(.secondary)
        } else if updater.state == .upToDate {
            HStack(spacing: 5) { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)); Text("You have the newest version") }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(nsColor: .systemGreen))
                .padding(.horizontal, 10).frame(height: 26).background(Color(nsColor: .systemGreen).opacity(0.13), in: Capsule())
        }
    }

    private func link(_ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.system(size: 12.5)).foregroundStyle(Look.blue) }.buttonStyle(.plain)
    }
}

#if REWARP_DEV
/// Dev recordings: the pane a shell asked for.
@MainActor @Observable final class DemoPane { static let shared = DemoPane(); var pane: SettingsView.Pane? }
#endif
