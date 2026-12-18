import Foundation
import NaturalLanguage
import Translation

/// `brief.docx` → `brief.en.docx`: the same file in another language, translated on this Mac by Apple's Translation.
/// Nothing is sent anywhere. Languages macOS has not loaded yet are named, and the app offers to load them.
public enum Translate {
    /// The endings a translation can be written in, as the same kind of file.
    static let same: Set<Format> = [.txt, .md, .srt, .vtt, .docx, .pptx, .xlsx, .html]

    public static func isLanguage(_ code: String) -> Bool { codes.contains(code.lowercased()) }
    static let codes: Set<String> = ["de", "en", "fr", "it", "es", "pt", "nl", "sv", "da", "nb", "fi", "pl", "tr", "ru", "uk", "ja", "zh", "ko", "ar", "he", "hi", "cs", "el", "hu", "ro", "id", "th", "vi", "ms", "ca", "hr", "sk"]

    /// Can this be asked for at all, before anything is read?
    static func possible(from: Format, to: Format) -> Bool {
        if same.contains(from), to == from { return true }
        if same.contains(from), from != .srt, from != .vtt, to == .pdf, [.docx, .txt, .md, .html].contains(from) { return true }
        if from.kind == .image, to == .txt { return true }
        if from.kind == .audio || from.kind == .video { return [.txt, .srt, .vtt].contains(to) }
        return false
    }

    /// Translates the file into `output`, keeping its kind. Other endings are made from that copy afterwards.
    static func file(_ input: URL, _ format: Format, to language: String, output: URL, progress: @escaping Progress) async throws {
        switch format {
        case .txt:
            try await write(lines(read(input), to: language, progress), output)
        case .md:
            try await write(markdown(read(input), to: language, progress), output)
        case .srt, .vtt:
            try await write(subtitles(read(input), to: language, progress), output)
        case .html:
            // Text between tags only; tags, scripts and styles stay as they were.
            try await write(html(read(input), to: language, progress), output)
        case .docx: try await office(input, output, to: language, parts: { $0.hasPrefix("word/") && $0.hasSuffix(".xml") && ($0.contains("document") || $0.contains("header") || $0.contains("footer") || $0.contains("footnotes") || $0.contains("endnotes")) }, paragraph: "w:p", text: "w:t", progress)
        case .pptx: try await office(input, output, to: language, parts: { $0.hasPrefix("ppt/") && $0.hasSuffix(".xml") && ($0.contains("slides/slide") || $0.contains("notesSlides/")) }, paragraph: "a:p", text: "a:t", progress)
        case .xlsx: try await office(input, output, to: language, parts: { $0 == "xl/sharedStrings.xml" || $0.hasPrefix("xl/worksheets/") && $0.hasSuffix(".xml") }, paragraph: "(?:si|is)", text: "t", progress)
        default: throw RewarpError.unsupported(from: format, to: format)
        }
    }

    // MARK: The texts of each kind of file

    private static func read(_ url: URL) throws -> String {
        guard let d = try? Data(contentsOf: url), d.count < 30_000_000 else { throw RewarpError.unreadable }
        guard let s = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) else { throw RewarpError.unreadable }
        return s
    }

    private static func write(_ s: String, _ url: URL) throws { try s.write(to: url, atomically: false, encoding: .utf8) }

    /// Line by line, so the shape of the text stays.
    static func lines(_ s: String, to language: String, _ progress: @escaping Progress) async throws -> String {
        let parts = s.components(separatedBy: "\n")
        let out = try await strings(parts, to: language, progress)
        return out.joined(separator: "\n")
    }

    /// Markdown: the words of each line; marks, code and links' targets stay.
    static func markdown(_ s: String, to language: String, _ progress: @escaping Progress) async throws -> String {
        var lines = s.components(separatedBy: "\n"), texts: [String] = [], places: [(Int, String, String)] = []
        var code = false
        let lead = try NSRegularExpression(pattern: #"^(\s*(?:#{1,6}\s+|[-*+]\s+(?:\[[ xX]\]\s+)?|\d{1,9}[.)]\s+|>\s*)*)(.*)$"#)
        for (i, l) in lines.enumerated() {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") || t.hasPrefix("~~~") { code.toggle(); continue }
            if code || t.isEmpty || t.hasPrefix("|") && t.allSatisfy({ "|-: ".contains($0) }) { continue }
            if t.hasPrefix("|") {
                // A table row: each cell on its own.
                let cells = t.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                for (c, cell) in cells.enumerated() where !cell.trimmingCharacters(in: .whitespaces).isEmpty { places.append((i, "cell\(c)", "")); texts.append(cell.trimmingCharacters(in: .whitespaces)) }
                continue
            }
            let ns = l as NSString
            guard let m = lead.firstMatch(in: l, range: NSRange(location: 0, length: ns.length)) else { continue }
            places.append((i, ns.substring(with: m.range(at: 1)), "")); texts.append(ns.substring(with: m.range(at: 2)))
        }
        let done = try await strings(texts, to: language, progress)
        // Rows of a table are put together again cell by cell.
        var rows: [Int: [Int: String]] = [:]
        for (k, p) in places.enumerated() {
            if p.1.hasPrefix("cell"), let c = Int(p.1.dropFirst(4)) { rows[p.0, default: [:]][c] = done[k] }
            else { lines[p.0] = p.1 + done[k] }
        }
        for (i, cells) in rows {
            var parts = lines[i].trimmingCharacters(in: .whitespaces).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            for (c, v) in cells where c < parts.count { parts[c] = " \(v) " }
            lines[i] = parts.joined(separator: "|")
        }
        return lines.joined(separator: "\n")
    }

    /// SubRip and WebVTT: the numbers and times stay, the lines of each cue are translated together.
    static func subtitles(_ s: String, to language: String, _ progress: @escaping Progress) async throws -> String {
        let blocks = s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n")
        var texts: [String] = [], at: [(Int, Int)] = []          // block, first text line
        for (b, block) in blocks.enumerated() {
            let ls = block.components(separatedBy: "\n")
            guard let t = ls.firstIndex(where: { $0.contains("-->") }), t + 1 < ls.count else { continue }
            texts.append(ls[(t + 1)...].joined(separator: " ")); at.append((b, t + 1))
        }
        let done = try await strings(texts, to: language, progress)
        var out = blocks
        for (k, (b, first)) in at.enumerated() {
            let ls = blocks[b].components(separatedBy: "\n")
            out[b] = (ls[..<first] + Transcript.wrap(done[k].split(separator: " ").map(String.init))).joined(separator: "\n")
        }
        return out.joined(separator: "\n\n")
    }

    static func html(_ s: String, to language: String, _ progress: @escaping Progress) async throws -> String {
        let re = try NSRegularExpression(pattern: #"(<(script|style)\b[^>]*>.*?</\2>|<[^>]*>)|([^<]+)"#, options: [.dotMatchesLineSeparators, .caseInsensitive])
        let ns = s as NSString
        let ms = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        let texts = ms.filter { $0.range(at: 3).location != NSNotFound }.map { decode(ns.substring(with: $0.range(at: 3))) }
        var done = try await strings(texts, to: language, progress).makeIterator()
        return ms.map { m in m.range(at: 3).location != NSNotFound ? encode(done.next() ?? "") : ns.substring(with: m.range) }.joined()
    }

    /// Word, PowerPoint and Excel: every paragraph is translated as one, the words go into its first piece of text and
    /// the other pieces are emptied. Styles, tables, pictures and the layout stay; a bold word inside a sentence does not.
    private static func office(_ input: URL, _ output: URL, to language: String, parts: (String) -> Bool, paragraph p: String, text t: String, _ progress: @escaping Progress) async throws {
        guard let zip = Zip(input) else { throw RewarpError.unreadable }
        let names = zip.names.sorted()
        var files: [(String, Data)] = [], xmls: [Int: String] = [:], paragraphs: [Int: [[Range]]] = [:]
        // First collect every paragraph of every part, so the whole document goes to the translator in one go.
        var texts: [String] = [], owner: [(file: Int, para: Int)] = []
        // A tab or a line break inside a paragraph parts it: «•<tab>text» and «8:10<tab>Train» stay in their places.
        // Word fields: a page number, a page count, a date… keep their result and part the sentence around it
        // («Page 2 of 5» → «Seite » 2 « von » 5). A contents list is a field too, and its entries are translated.
        let token = try NSRegularExpression(pattern: "<\(p)\\b[^>]*/>|<\(p)(?=[ >])[^>]*>|</\(p)>|<\(t)(?=[ >])[^>]*>([^<]*)</\(t)>|<(?:w:tab|w:br|w:cr|a:br)\\b[^>]*/>|<w:fldChar\\b[^>]*w:fldCharType=\"(begin|separate|end)\"[^>]*/?>|<w:instrText\\b[^>]*>([^<]*)</w:instrText>|<w:fldSimple\\b[^>]*w:instr=\"([^\"]*)\"[^>]*>|</w:fldSimple>")
        for name in names {
            guard let data = zip.read(name) else { throw RewarpError.unreadable }
            files.append((name, data))
            guard parts(name), let xml = String(data: data, encoding: .utf8) else { continue }
            let f = files.count - 1
            xmls[f] = xml
            let ns = xml as NSString
            var stack: [[Range]] = [], paras: [[Range]] = []
            var fields: [(code: String, result: Bool)] = []          // open Word fields, innermost last
            func kept() -> Bool { fields.contains { $0.result && keepsResult($0.code) } }
            for m in token.matches(in: xml, range: NSRange(location: 0, length: ns.length)) {
                let s = ns.substring(with: m.range)
                if m.range(at: 2).location != NSNotFound {                 // fldChar
                    switch ns.substring(with: m.range(at: 2)) {
                    case "begin": fields.append(("", false))
                    case "separate": if !fields.isEmpty { fields[fields.count - 1].result = true }
                    default: _ = fields.popLast()
                    }
                    continue
                }
                if m.range(at: 3).location != NSNotFound { if !fields.isEmpty { fields[fields.count - 1].code += ns.substring(with: m.range(at: 3)) }; continue }
                if m.range(at: 4).location != NSNotFound { fields.append((ns.substring(with: m.range(at: 4)), true)); continue }
                if s == "</w:fldSimple>" { _ = fields.popLast(); continue }
                if s.hasPrefix("</") { if let top = stack.popLast(), !top.isEmpty { paras.append(top) } }
                else if s.hasPrefix("<w:tab") || s.hasPrefix("<w:br") || s.hasPrefix("<w:cr") || s.hasPrefix("<a:br") {
                    if let top = stack.last, !top.isEmpty { paras.append(top); stack[stack.count - 1] = [] }
                }
                else if m.range(at: 1).location != NSNotFound {
                    if stack.isEmpty { stack.append([]) }
                    stack[stack.count - 1].append(Range(text: m.range(at: 1), value: decode(ns.substring(with: m.range(at: 1))), fixed: kept()))
                } else if !s.hasSuffix("/>") { stack.append([]) }
            }
            for (i, para) in paras.enumerated() {
                let joined = para.map(\.value).joined()
                if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { texts.append(joined); owner.append((f, i)) }
            }
            paragraphs[f] = paras
        }
        let done = try await strings(texts, to: language, progress)
        var put: [Int: [(NSRange, String)]] = [:]
        for (k, o) in owner.enumerated() {
            let para = paragraphs[o.file]![o.para]
            if para.contains(where: \.fixed) {
                // The sentence went whole («Page 1 of 4» → «Seite 1 von 4»); cut it again at the kept numbers.
                guard let pieces = split(done[k], at: para) else { continue }          // can't be placed: stays as it was
                for (r, v) in Swift.zip(para, pieces) where !r.fixed { put[o.file, default: []].append((r.text, encode(v))) }
            } else {
                for (j, r) in para.enumerated() { put[o.file, default: []].append((r.text, j == 0 ? encode(done[k]) : "")) }
            }
        }
        for (f, edits) in put {
            let xml = NSMutableString(string: xmls[f]!)
            for (r, s) in edits.sorted(by: { $0.0.location > $1.0.location }) { xml.replaceCharacters(in: r, with: s) }
            // The first piece now holds spaces at its ends: Word only keeps them with xml:space.
            var out = xml as String
            if t == "w:t" { out = out.replacingOccurrences(of: "<w:t>", with: "<w:t xml:space=\"preserve\">") }
            files[f].1 = Data(out.utf8)
        }
        try ZipWriter.write(files, to: output, pack: true)
    }
    private struct Range { var text: NSRange; var value: String; var fixed = false }
    /// The translation of a paragraph with kept field results, cut back into one value per run: each kept result must
    /// be found again in order; the text between two of them goes to the first free run there, the others get "".
    private static func split(_ t: String, at para: [Range]) -> [String]? {
        var out = [String](repeating: "", count: para.count), rest = Substring(t), free: Int? = nil
        func give(_ piece: Substring) -> Bool {
            if let f = free { out[f] += piece; return true }
            return piece.trimmingCharacters(in: .whitespaces).isEmpty
        }
        for (i, r) in para.enumerated() {
            if !r.fixed { if free == nil { free = i }; continue }
            guard let hit = rest.range(of: r.value) else { return nil }
            guard give(rest[..<hit.lowerBound]) else { return nil }
            out[i] = r.value; rest = rest[hit.upperBound...]; free = nil
        }
        return give(rest) ? out : nil
    }
    /// Fields whose result is a number or a date: Word works it out again, so it is left as it is.
    static func keepsResult(_ code: String) -> Bool {
        let word = code.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map { $0.uppercased() } ?? ""
        return ["PAGE", "NUMPAGES", "SECTIONPAGES", "SECTION", "PAGEREF", "NOTEREF", "SEQ", "DATE", "TIME", "CREATEDATE", "SAVEDATE", "PRINTDATE", "EDITTIME", "NUMWORDS", "NUMCHARS", "FILESIZE", "AUTONUM", "AUTONUMLGL", "AUTONUMOUT", "LISTNUM", "=" ].contains(word)
    }

    static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        let re = try! NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);")
        for m in re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).reversed() {
            let ns = out as NSString
            let hex = ns.substring(with: m.range(at: 1)) == "x"
            if let v = UInt32(ns.substring(with: m.range(at: 2)), radix: hex ? 16 : 10), let u = Unicode.Scalar(v) { out = ns.replacingCharacters(in: m.range, with: String(u)) }
        }
        return out.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
    }

    static func encode(_ s: String) -> String { Markdown.escape(s) }

    // MARK: Translating

    /// Each string on its own; the spaces around it, and strings without words, stay exactly as they were.
    static func strings(_ items: [String], to language: String, _ progress: @escaping Progress) async throws -> [String] {
        guard NewMac.hasTranslation, #available(macOS 26, *) else { throw RewarpError.needsNewerMac(.translation) }
        let words = items.enumerated().filter { $0.element.contains(where: \.isLetter) }
        guard !words.isEmpty else { throw RewarpError.noText }
        let sample = words.map(\.element).joined(separator: "\n").prefix(20_000)
        let r = NLLanguageRecognizer()
        r.processString(String(sample))
        guard let found = r.dominantLanguage else { throw RewarpError.noText }
        let source = Locale.Language(identifier: found.rawValue), target = Locale.Language(identifier: language)
        guard source.languageCode != target.languageCode else { throw RewarpError.sameLanguage }
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: break
        case .supported: throw RewarpError.needsLanguage(from: source.minimalIdentifier, to: target.minimalIdentifier)
        default: throw RewarpError.cantTranslate
        }
        let session = TranslationSession(installedSource: source, target: target)
        var out = items, done = 0
        // Small batches, so the bar moves while a long document translates.
        progress(0.02)
        for chunk in stride(from: 0, to: words.count, by: 12).map({ Array(words[$0..<min($0 + 12, words.count)]) }) {
            try Task.checkCancellation()
            let requests = chunk.map { TranslationSession.Request(sourceText: $0.element.trimmingCharacters(in: .whitespacesAndNewlines), clientIdentifier: String($0.offset)) }
            let answers: [TranslationSession.Response]
            do { answers = try await session.translations(from: requests) } catch { throw error is CancellationError ? error : RewarpError.cantTranslate }
            for a in answers {
                guard let id = a.clientIdentifier.flatMap(Int.init) else { continue }
                let old = items[id]
                let head = old.prefix { $0.isWhitespace }, tail = String(old.reversed().prefix { $0.isWhitespace }.reversed())
                out[id] = head + a.targetText + (head.count == old.count ? "" : tail)
            }
            done += chunk.count
            progress(Double(done) / Double(words.count))
        }
        return out
    }
}
