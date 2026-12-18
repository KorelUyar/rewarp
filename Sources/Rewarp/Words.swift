import Foundation
import RewarpCore

/// Everything the app says about a file. Short, and always with what to do next.
enum Words {
    /// «English», in the language the app speaks.
    /// In the language the texts around it are shown in.
    static func language(_ code: String) -> String { Locale(identifier: Bundle.main.preferredLocalizations.first ?? AppLanguage.current.rawValue).localizedString(forLanguageCode: code) ?? code }
    static func size(_ n: Int64) -> String { n.formatted(.byteCount(style: .file)).replacingOccurrences(of: "kB", with: "KB") }   // as Finder writes it

    static func done(_ r: Record) -> String {
        if let n = r.merged { return String(localized: "\(n) files, now one \(r.to.rawValue.uppercased())") }
        if let l = r.modifiers.translate { return String(localized: "Translated to \(language(l))") }
        if r.repackaged { return String(localized: "Repackaged, no quality lost") }
        return String(localized: "\(size(r.before)), now \(size(r.after))")
    }

    // MARK: Rows of the menu

    static func stem(_ r: Record) -> String { ParsedName(r.output.lastPathComponent)?.stem ?? r.output.deletingPathExtension().lastPathComponent }

    /// What was typed after the stem: `.en.docx`, `.pdf`, `+25mb.mp4`.
    static func typed(_ r: Record) -> String {
        let ext = "." + r.output.pathExtension
        if let t = r.modifiers.translate { return ".\(t)\(ext)" }
        var plus = ""
        if let b = r.modifiers.maxBytes { plus += b >= 1_000_000 ? "+\(trim(Double(b) / 1e6))mb" : "+\(trim(Double(b) / 1e3))kb" }
        if let l = r.modifiers.lines { plus += l == 2160 ? "+4k" : "+\(l)p" }
        if r.modifiers.min { plus += "+min" }
        if r.modifiers.noBackground { plus += "+nobg" }
        if r.modifiers.noMetadata { plus += "+nometa" }
        return plus + ext
    }
    private static func trim(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }

    static func oldEnding(_ r: Record) -> String { r.merged != nil ? "" : "." + (r.originalName as NSString).pathExtension }
    static func back(_ r: Record) -> String { r.merged != nil ? String(localized: "The PDF is in the Bin, the folder stays") : String(localized: "Back to \(r.originalName)") }

    /// The second line: what happened, in plain words, and how big it is now.
    static func line(_ r: Record) -> String {
        let after = size(r.after)
        if let n = r.merged { return String(localized: "\(n) files → 1 PDF, \(after)") }
        let photo = r.from.kind == .image && r.to == .txt
        if let t = r.modifiers.translate {
            return photo ? String(localized: "From a photo, in \(language(t)), \(after)") : String(localized: "Translated to \(language(t)), \(after)")
        }
        if photo { return String(localized: "Text from a photo, \(after)") }
        if (r.from.kind == .audio || r.from.kind == .video) && r.to.kind == .text { return String(localized: "Written down, \(after)") }
        if r.modifiers.noBackground { return String(localized: "Background removed") }
        if r.repackaged { return String(localized: "Repackaged, no quality lost") }
        if r.modifiers.maxBytes != nil || r.modifiers.min || r.from == r.to { return String(localized: "From \(size(r.before)) to \(after)") }
        return String(localized: "From \(r.from.rawValue.uppercased()), \(size(r.before)) → \(after)")
    }

    /// «2 min», «1 h», then the clock time, then the day.
    static func when(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 60 { return String(localized: "now") }
        if s < 3600 { return String(localized: "\(Int(s / 60)) min") }
        if Calendar.current.isDateInToday(d) && s < 4 * 3600 { return String(localized: "\(Int(s / 3600)) h") }
        if Calendar.current.isDateInToday(d) || Calendar.current.isDateInYesterday(d) { return d.formatted(date: .omitted, time: .shortened) }
        return d.formatted(.dateTime.day().month(.abbreviated))
    }

    /// The second line while it runs, with the time left once it can be told.
    /// What each running row last said about the time left, and since when.
    @MainActor private static var said: [UUID: (Date, Int)] = [:]

    @MainActor static func working(_ i: Item) -> String {
        let name = ParsedName(i.file.lastPathComponent)
        let what: String
        if let t = name?.modifiers.translate { what = String(localized: "Translating to \(language(t))") }
        else if let b = name?.modifiers.maxBytes { what = String(localized: "Making it \(size(Int64(b)))") }
        else if i.to.kind == .text, i.file.pathExtension != "pdf" { what = String(localized: "Writing it down") }
        else { what = String(localized: "Converting to \(i.to.rawValue.uppercased())") }
        let now = Date(), spent = now.timeIntervalSince(i.started), p = i.shown
        // An estimate only once it can be trusted: a real part done and some time spent.
        guard p > 0.15, spent > 3 else { return what }
        let left = spent * (1 - p) / p
        // The row's name and ending already say what happens: once there is an estimate, the line is only the time.
        let n = left < 60 ? max(5, Int((left / 5).rounded(.up)) * 5) : Int((left / 60).rounded()) * 60
        if let (since, was) = said[i.id], n >= was {
            // A time left never goes up: a rising estimate falls back to the plain line.
            if n > was { return what }
            // Never «About 5 s left» for longer than 5 s; «Almost done» only when most of it is done.
            if now.timeIntervalSince(since) > Double(n) { return p > 0.6 ? String(localized: "Almost done") : what }
        } else { said[i.id] = (now, n) }
        if n < 60 { return String(localized: "About \(n) s left") }
        return String(localized: "About \(n / 60) min left")
    }

    static func failed(_ e: RewarpError, to: Format) -> String {
        let name = to.rawValue.uppercased()
        switch e {
        case .unsupported(let from, _):
            return from.map { String(localized: "\($0.rawValue.uppercased()) can’t become \(name)") } ?? String(localized: "This file can’t become \(name)")
        case .modifierNotPossible: return String(localized: "That doesn’t work for this kind of file")
        case .unreadable: return String(localized: "The file is damaged or incomplete")
        case .unknownCodec: return String(localized: "macOS can’t open this kind of file")
        case .protected: return String(localized: "The file is protected")
        case .noAudio: return String(localized: "This video has no sound")
        case .noText: return String(localized: "There is no text in this picture")
        case .sameLanguage: return String(localized: "It is in that language already")
        case .needsLanguage(let a, let b): return String(localized: "macOS needs to load \(Words.language(a)) and \(Words.language(b)) once")
        case .emptyFolder: return String(localized: "There are no pictures or PDFs in this folder")
        case .tooBig: return String(localized: "That is too much for one file")
        case .protectedPart(let n): return String(localized: "\(n) has a password")
        case .unreadablePart(let n): return String(localized: "\(n) can’t be read")
        case .needsSpeech(let l): return String(localized: "Needs Apple’s \(language(String(l.prefix(2)))) speech model once")
        case .noSpeech: return String(localized: "Nobody speaks in this recording")
        case .noLanguage: return String(localized: "This Mac can’t write down that language")
        case .cantTranslate: return String(localized: "Can’t translate into that language")
        case .needsNewerMac(.translation): return String(localized: "Translation needs macOS 26")
        case .needsNewerMac(.transcript): return String(localized: "Transcripts need macOS 26")
        case .noSubject: return String(localized: "Nothing to cut out in this picture")
        case .noSmaller: return String(localized: "\(name) can’t get smaller. Try +min.jpg")
        case .tooSmallTarget: return String(localized: "It can’t get that small")
        case .changedMeanwhile: return String(localized: "The file changed while converting")
        case .stillWriting: return String(localized: "Another app is still writing to it")
        case .notDownloaded: return String(localized: "Download it from iCloud first")
        case .noSpace: return String(localized: "Not enough free space")
        case .noPermission: return String(localized: "No permission for this folder")
        case .originalGone: return String(localized: "The original isn’t kept any more")
        case .failed: return String(localized: "That didn’t work")
        }
    }
}
