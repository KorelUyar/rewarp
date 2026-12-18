import AppKit
import RewarpCore
import SwiftUI

/// What the menu bar icon opens: on or off, what is converting now, what was converted, each with its way back.
/// Empty, it shows the one thing the app does, once, and four names to try.
struct MenuView: View {
    let model: Model
    var openSettings: () -> Void = {}
    @State private var arrived = false

    var body: some View {
        VStack(spacing: 0) {
            Header(model: model)
            VStack(spacing: 0) {
                if let r = Updater.shared.latest { UpdateCard(release: r).padding(.bottom, 6) }
                if model.paused {
                    Text("Turn it on and new renames convert again. Nothing below changes.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Look.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .padding(.bottom, 4)
                        .transition(Look.swap)
                }
                if model.isEmpty {
                    EmptyCard(open: model.opened)
                        .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.12))))
                } else {
                    groups.opacity(model.paused ? 0.5 : 1)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.12))))
                }
            }
            .padding(.horizontal, 6).padding(.bottom, 6)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
            HStack(spacing: 4) {
                FooterButton(icon: "gearshape", title: "Settings…", key: "⌘,", action: openSettings)
                    .keyboardShortcut(",", modifiers: .command)
                Spacer()
                FooterButton(icon: "power", title: "Quit", key: nil) { NSApp.terminate(nil) }
            }
            .padding(6)
        }
        .frame(width: 340)
        // The header stays where it is while the popup changes height; only the body moves.
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(Look.move, value: shape)
    }

    /// What decides the popup's height: when it changes, the body moves with the spring.
    private var shape: [Int] { [model.isEmpty ? 1 : 0, model.paused ? 1 : 0, model.sections.count] + model.sections.map(\.rows.count) }

    private var groups: some View {
        let sections = model.sections
        let rows = sections.reduce(0) { $0 + $1.rows.count }
        let order = Dictionary(sections.flatMap(\.rows).enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(sections, id: \.title) { s in
                    Text(s.title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
                    ForEach(s.rows) { row in
                        let i = order[row.id] ?? 0
                        Group {
                            switch row {
                            case .now(let item): NowRow(item: item)
                            case .done(let r): DoneRow(record: r, undone: model.justUndone.contains(r.id))
                            }
                        }
                        .modifier(Arrive(index: i, open: model.opened))
                        // A finished row: the running one is gone in 90 ms, then the done one comes in. Never both.
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.1)), removal: .opacity.animation(.easeOut(duration: 0.09))))
                    }
                }
            }
        }
        .scrollDisabled(rows < 7)
        .frame(height: min(400, CGFloat(rows) * 52 + CGFloat(sections.count) * 27 + 4))
    }
}

/// Rows come in once when the popup opens, one after the other, and then stay still.
private struct Arrive: ViewModifier {
    let index: Int, open: Int
    @State private var shown = false
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 6)
            .onAppear { go() }
            .onChange(of: open) { shown = false; go() }
    }
    private func go() {
        if Look.reduceMotion { shown = true; return }
        withAnimation(Look.move.delay(Double(min(index, 12)) * 0.025)) { shown = true }
    }
}

// MARK: - Header

private struct Header: View {
    let model: Model
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "Rewarp").font(.system(size: 14, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(model.paused ? Color.secondary.opacity(0.6) : Color(nsColor: .systemGreen)).frame(width: 6, height: 6)
                    Text(status).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        .id(model.paused).transition(Look.swap)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(get: { !model.paused }, set: { model.paused = !$0 }))
                .toggleStyle(.switch).tint(Look.blue).labelsHidden().controlSize(.small)
                .accessibilityLabel(Text("Convert renamed files"))
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 12)
    }

    private var status: String {
        if model.paused { return String(localized: "Paused") }
        let open = Prefs.shared.folders.filter { !model.closed.contains($0) }
        if open.count == 1 { return String(localized: "On in \(FileManager.default.displayName(atPath: open[0].path))") }
        return String(localized: "On in \(open.count) folders")
    }
}

// MARK: - Rows

/// The stem and, in blue, what was typed after it.
struct NameChip: View {
    let stem: String, ending: String
    var size: CGFloat = 13
    var body: some View {
        HStack(spacing: 3) {
            Text(verbatim: stem).font(.system(size: size, weight: .medium)).lineLimit(1).truncationMode(.middle).layoutPriority(0)
            Text(verbatim: ending).font(.system(size: size - 0.5, weight: .semibold)).foregroundStyle(Look.blue)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(Look.tint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .fixedSize().layoutPriority(1)
                .contentTransition(.opacity)
        }
    }
}

private struct DoneRow: View {
    let record: Record
    let undone: Bool
    @State private var thumb: NSImage?
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Thumb(image: thumb, size: 36).opacity(undone ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 2) {
                NameChip(stem: Words.stem(record), ending: undone ? Words.oldEnding(record) : Words.typed(record)).opacity(undone ? 0.55 : 1)
                    .id(undone).transition(Look.swap)
                Text(undone ? Words.back(record) : Words.line(record)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                    .id(undone).transition(Look.swap)
            }
            Spacer(minLength: 6)
            ZStack(alignment: .trailing) {
                if undone {
                    Text("Undone").font(.system(size: 12)).foregroundStyle(.secondary).transition(Look.swap)
                } else if hover {
                    Button { Model.shared.undo(record) } label: {
                        Text("Undo").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Look.blue)
                            .padding(.horizontal, 11).frame(height: 26).background(Look.tint, in: Capsule())
                    }
                    .buttonStyle(.plain).help(Text("Bring back \(record.originalName)"))
                    // The two never overlap: the old one leaves in 60 ms, the new one comes after it.
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.92)).animation(.easeOut(duration: 0.14).delay(0.06)),
                                            removal: .opacity.animation(.easeOut(duration: 0.06))))
                } else {
                    Text(Words.when(record.date)).font(.system(size: 12)).foregroundStyle(.tertiary).monospacedDigit()
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.14).delay(0.06)), removal: .opacity.animation(.easeOut(duration: 0.06))))
                }
            }
            .frame(width: 58, alignment: .trailing)
        }
        .padding(.leading, 8).padding(.trailing, 10).frame(height: 52)
        .background(hover ? Look.fill.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(Look.pop) { hover = h && !undone } }
        .onTapGesture { NSWorkspace.shared.activateFileViewerSelecting([undone ? record.output.deletingLastPathComponent().appendingPathComponent(record.originalName) : record.output]) }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([record.output]) }
            if !undone { Button("Undo") { Model.shared.undo(record) } }
            Button("Copy Path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(record.output.path, forType: .string) }
        }
        .task(id: undone) { thumb = await Thumbnails.make(undone ? record.output.deletingLastPathComponent().appendingPathComponent(record.originalName) : record.output, undone ? record.from.kind : record.to.kind) }
        .accessibilityElement(children: .combine)
    }
}

/// A conversion that runs right now: the row fills blue from the left, like the ending did in the first start.
private struct NowRow: View {
    let item: Item
    @State private var flash = -0.4

    var body: some View {
        let p = item.isOver ? 1 : item.shown
        HStack(spacing: 10) {
            Thumb(image: item.thumb, size: 36)
                .overlay {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.6).offset(x: g.size.width * flash)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).allowsHitTesting(false)
                }
            VStack(alignment: .leading, spacing: 2) {
                NameChip(stem: item.stem, ending: item.newEnding)
                // Looked at again each second: a time left that stopped being true turns into «Almost done».
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(Words.working(item)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                }
            }
            Spacer(minLength: 6)
            Text(verbatim: "\(Int((p * 100).rounded())) %").font(.system(size: 12, weight: .semibold)).foregroundStyle(Look.blue).monospacedDigit()
                .contentTransition(.numericText(value: p)).animation(Look.ease(0.3), value: Int(p * 100))
                .frame(width: 58, alignment: .trailing)
        }
        .padding(.leading, 8).padding(.trailing, 10).frame(height: 52)
        .background(alignment: .leading) {
            GeometryReader { g in
                let w = g.size.width * p
                HStack(spacing: 0) {
                    Look.tint
                    LinearGradient(colors: [Look.tint, Look.tintStrong], startPoint: .leading, endPoint: .trailing).frame(width: min(46, w))
                }
                .frame(width: w).animation(Look.ease(0.4), value: p)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .onChange(of: item.isOver) { _, over in
            guard over, !Look.reduceMotion else { return }
            withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.8)) { flash = 1.2 }
        }
    }
}

// MARK: - Cards

private struct UpdateCard: View {
    let release: Release
    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Rewarp \(release.version) is here").font(.system(size: 13, weight: .semibold))
                Text("Undo and your originals stay as they are.").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            Button { Updater.shared.install() } label: {
                Text("Update").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 13).frame(height: 28).background(Look.blue, in: Capsule())
            }
            .buttonStyle(.plain).disabled(Updater.shared.state == .working)
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 10)
        .background(Look.tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 2)
    }
}

/// Nothing converted yet: the rename plays once, then four names to try.
private struct EmptyCard: View {
    let open: Int
    @State private var phase = 0          // 0 ending, 1 selected, 2 typing, 3 done
    @State private var typed = ""
    @State private var flash = -0.4
    private static let photo = Bundle.main.url(forResource: "holiday", withExtension: "heic").flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Thumb(image: Self.photo, size: 46).frame(width: 64, height: 46)
                    .overlay {
                        GeometryReader { g in
                            LinearGradient(colors: [.clear, .white.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: g.size.width * 0.6).offset(x: g.size.width * flash)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous)).allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 0) {
                        Text(verbatim: "holiday.").font(.system(size: 15, weight: .semibold))
                        ending
                    }
                    Text(verbatim: phase == 3 ? "JPEG image, 501 KB" : "HEIF image, 267 KB")
                        .font(.system(size: 12, weight: phase == 3 ? .semibold : .regular))
                        .foregroundStyle(phase == 3 ? AnyShapeStyle(Look.blue) : AnyShapeStyle(.secondary))
                        .id(phase == 3).transition(Look.swap)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                example("brief", ".en.docx", "in English")
                example("Scans", ".pdf", "a folder as one PDF")
                example("photo", ".jpg", "another format")
                example("clip", "+25mb.mp4", "at most 25 MB")
            }
            Text("Rename it back and you have the original again.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Look.tint, .clear], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .task(id: open) { await play() }
    }

    @ViewBuilder private var ending: some View {
        switch phase {
        case 0: Text(verbatim: "heic").font(.system(size: 15, weight: .semibold))
        case 1: Text(verbatim: "heic").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 1).background(Look.blue, in: RoundedRectangle(cornerRadius: 3))
        case 2: HStack(spacing: 0) { Text(verbatim: typed).font(.system(size: 15, weight: .semibold)); Rectangle().fill(Look.blue).frame(width: 1.5, height: 17) }
        default: Text(verbatim: "jpg").font(.system(size: 15, weight: .semibold))
        }
    }

    private func play() async {
        phase = 0; typed = ""; flash = -0.4
        if Look.reduceMotion { phase = 3; return }
        try? await Task.sleep(for: .milliseconds(500)); phase = 1
        try? await Task.sleep(for: .milliseconds(600)); phase = 2
        for c in "jpg" { try? await Task.sleep(for: .milliseconds(130)); typed.append(c) }
        try? await Task.sleep(for: .milliseconds(260))
        withAnimation(.easeOut(duration: 0.25)) { phase = 3 }
        withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 0.8)) { flash = 1.2 }
    }

    private func example(_ stem: String, _ typed: String, _ what: LocalizedStringKey) -> some View {
        HStack {
            NameChip(stem: stem, ending: typed, size: 12.5)
            Spacer(minLength: 8)
            Text(what).font(.system(size: 12.5)).foregroundStyle(.secondary)
        }
    }
}

private struct FooterButton: View {
    let icon: String, title: LocalizedStringKey, key: String?
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13)).opacity(0.7)
                Text(title).font(.system(size: 13))
                if let key { Text(verbatim: key).font(.system(size: 12)).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 9).frame(height: 30)
            .background(hover ? Look.fill.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
