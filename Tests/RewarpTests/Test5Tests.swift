import Foundation
import PDFKit
import Testing
@testable import RewarpCore

/// Translation, folders into one file, transcripts, Markdown, tables and slides.
@Suite(.serialized) struct Test5Tests {
    static let files = Bundle.module.resourceURL!.appendingPathComponent("Files")

    // MARK: names

    @Test func translationNames() {
        let n = ParsedName("brief.en.docx")!
        #expect(n.stem == "brief" && n.ext == "docx" && n.modifiers.translate == "en" && n.cleanName == "brief.en.docx")
        #expect(ParsedName("talk+de.srt")!.modifiers.language == "de")
        #expect(ParsedName("talk+de.srt")!.modifiers.translate == nil)
        #expect(ParsedName("do+it.jpg") == nil || ParsedName("do+it.jpg")!.modifiers.language == nil)
        #expect(ParsedName("clip.25mb.mp4")!.modifiers.maxBytes == 25_000_000)
        #expect(ParsedName("v1.2.final.docx")!.modifiers.isEmpty)
        #expect(ParsedName("Mr.Smith.docx")!.modifiers.isEmpty)
        #expect(throws: RewarpError.modifierNotPossible) { try Converter.check(from: .docx, to: .pdf, mods: ParsedName("a.de.pdf+5mb")!.modifiers) }
        #expect(throws: RewarpError.unsupported(from: .pdf, to: .pdf)) { try Converter.check(from: .pdf, to: .pdf, mods: ParsedName("a.de.pdf")!.modifiers) }
    }

    // MARK: translation (needs the languages loaded in macOS; English and German are on the test Mac)

    @Test func translateTextKeepsShape() async throws {
        let d = try Desk()
        try "Rivers carry more than water.\n\n  In spring the snow melts earlier.\n12345\n".write(to: d["a.txt"], atomically: true, encoding: .utf8)
        let was = d.data("a.txt")
        let r = try #require(try await d.rename("a.txt", "a.de.txt")?.record)
        let s = try String(contentsOf: d["a.de.txt"], encoding: .utf8)
        #expect(s.contains("Wasser") && s.contains("\n\n  ") && s.contains("\n12345\n"))
        #expect(d.names == ["a.de.txt"])
        try await d.engine.undo(r.id)
        #expect(d.names == ["a.txt"] && d.data("a.txt") == was)
    }

    @Test func translateWordKeepsTheFile() async throws {
        let d = try Desk()
        try FileManager.default.copyItem(at: Self.files.appendingPathComponent("paper.docx"), to: d["paper.docx"])
        let r = try #require(try await d.rename("paper.docx", "paper.de.docx")?.record)
        #expect(r.to == .docx)
        let doc = try #require(WordDocument(d["paper.de.docx"]))
        let text = doc.parts.map(\.html).joined()
        #expect(text.contains("Fluss") || text.contains("Flüsse"))
        // Still a Word file that turns into the same number of pages, give or take one.
        let out = d.dir.appendingPathComponent("p.pdf")
        try PagePrinter.write(doc, to: out, scratch: d.dir) { _ in }
        #expect((4...6).contains(PDFDocument(url: out)?.pageCount ?? 0))
    }

    @Test func translateSameLanguageSaysSo() async throws {
        let d = try Desk()
        try "Rivers carry more than water, and more than that.".write(to: d["a.txt"], atomically: true, encoding: .utf8)
        #expect(try await d.rename("a.txt", "a.en.txt")?.error == .sameLanguage)
        #expect(d.names == ["a.en.txt"])            // nothing changed but the name the person typed
    }

    @Test func translateHostile() async throws {
        let d = try Desk()
        // Markup in a text stays text; an empty file and a file without words are refused, not emptied.
        try Data().write(to: d["e.md"])
        #expect(try await d.rename("e.md", "e.de.md")?.error != nil)
        try "1234 5678\n----\n".write(to: d["n.txt"], atomically: true, encoding: .utf8)
        #expect(try await d.rename("n.txt", "n.de.txt")?.error == .noText)
        #expect(d.data("n.de.txt") == Data("1234 5678\n----\n".utf8))
        // A broken Word file.
        try Data("PK\u{3}\u{4}garbage".utf8).write(to: d["b.docx"])
        #expect(try await d.rename("b.docx", "b.de.docx")?.error == .unreadable)
    }

    @Test func olderMacSaysWhatIsMissing() async throws {
        // On macOS 14 and 15 translation and transcripts say so in their own words; the file stays as it was.
        NewMac.pretendOld = true
        defer { NewMac.pretendOld = false }
        let d = try Desk()
        try FileManager.default.copyItem(at: Self.files.appendingPathComponent("paper.docx"), to: d["p.docx"])
        let before = d.data("p.docx")
        #expect(try await d.rename("p.docx", "p.de.docx")?.error == .needsNewerMac(.translation))
        #expect(d.data("p.de.docx") == before)
        #expect(try await d.rename("p.de.docx", "p.de.pdf")?.error == .needsNewerMac(.translation))
        try d.clip("talk.mp4", 2)
        #expect(try await d.rename("talk.mp4", "talk.txt")?.error == .needsNewerMac(.transcript))
        #expect(throws: RewarpError.needsNewerMac(.translation)) { try Converter.check(from: .jpg, to: .txt, mods: ParsedName("menu.en.txt")!.modifiers) }
        // Without a translation, the same Mac still converts: the gate is only on the macOS 26 features.
        try FileManager.default.copyItem(at: Self.files.appendingPathComponent("paper.docx"), to: d["q.docx"])
        #expect(try await d.rename("q.docx", "q.pdf")?.record != nil)
    }

    @Test func pageNumbersStayFields() async throws {
        // «Page {PAGE} of {NUMPAGES}» is translated as one sentence and cut again at the fields, which keep their numbers.
        let d = try Desk()
        try FileManager.default.copyItem(at: Self.files.appendingPathComponent("paper.docx"), to: d["p.docx"])
        #expect(try await d.rename("p.docx", "p.de.docx")?.error == nil)
        let footer = String(decoding: try #require(Zip(d["p.de.docx"])?.read("word/footer1.xml")), as: UTF8.self)
        let runs = footer.matches(of: #/<w:t[^>]*>([^<]*)</w:t>/#).map { String($0.1) }
        #expect(runs == ["Seite ", "1", " von ", "4"])
        #expect(footer.contains(" PAGE ") && footer.contains(" NUMPAGES "))
    }

    @Test func markdownTranslationKeepsMarks() async throws {
        let s = try await Translate.markdown("# Trip notes\n\nWe took the **early train**.\n\n```\nlet x = 1\n```\n| Day | Note |\n|---|---|\n| Mon | sunny |\n", to: "de") { _ in }
        #expect(s.hasPrefix("# ") && s.contains("**") && s.contains("```\nlet x = 1\n```") && s.contains("|---|---|"))
    }

    // MARK: a folder becomes one file

    @Test func folderToPDF() async throws {
        let d = try Desk()
        let folder = d["Scans"]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try d.photo("Scans/page 2.jpg", "800x1100"); try d.photo("Scans/page 10.png", "800x1100"); try d.photo("Scans/page 1.jpg", "1100x800")
        try FileManager.default.copyItem(at: Self.files.appendingPathComponent("one.pdf").existing ?? Self.makePDF(d), to: folder.appendingPathComponent("page 3.pdf"))
        try "notes".write(to: folder.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.jpg"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        try FileManager.default.moveItem(at: folder, to: d["Scans.pdf"])
        _ = await d.engine.renamed(folder, to: d["Scans.pdf"])
        await d.engine.idle()
        let r = try #require(d.last?.record)
        #expect(r.merged == 4)
        #expect(d.names == ["Scans", "Scans.pdf"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == before)       // the folder is untouched
        let pdf = try #require(PDFDocument(url: d["Scans.pdf"]))
        #expect(pdf.pageCount == 4)
        #expect(pdf.page(at: 0)!.bounds(for: .mediaBox).width == 595 && pdf.page(at: 0)!.bounds(for: .mediaBox).height < 595)   // page 1 first, wide
        try await d.engine.undo(r.id)
        #expect(d.names == ["Scans"])
    }

    @Test func folderWithoutPictures() async throws {
        let d = try Desk()
        try FileManager.default.createDirectory(at: d["Notes"], withIntermediateDirectories: true)
        try "x".write(to: d["Notes/a.txt"], atomically: true, encoding: .utf8)
        try FileManager.default.moveItem(at: d["Notes"], to: d["Notes.pdf"])
        _ = await d.engine.renamed(d["Notes"], to: d["Notes.pdf"])
        await d.engine.idle()
        #expect(d.last?.error == .emptyFolder)
        #expect(d.names == ["Notes"])
    }

    @Test func folderToOtherThingsIsNotOurs() async throws {
        let d = try Desk()
        try FileManager.default.createDirectory(at: d["Photos 2025"], withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: d["Photos 2025"], to: d["Photos 2025.v2"])
        #expect(await d.engine.renamed(d["Photos 2025"], to: d["Photos 2025.v2"]) == nil)
        try FileManager.default.moveItem(at: d["Photos 2025.v2"], to: d["Photos.docx"])
        #expect(await d.engine.renamed(d["Photos 2025.v2"], to: d["Photos.docx"]) == nil)
    }

    static func makePDF(_ d: Desk) throws -> URL {
        let u = d.dir.deletingLastPathComponent().appendingPathComponent("one-page.pdf")
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        let c = CGContext(u as CFURL, mediaBox: &box, nil)!
        c.beginPDFPage(nil); c.fill(CGRect(x: 50, y: 50, width: 100, height: 100)); c.endPDFPage(); c.closePDF()
        return u
    }

    // MARK: transcripts, Markdown, tables

    @Test func transcriptToSubtitles() async throws {
        let d = try Desk()
        try d.sh("/usr/bin/say", ["-o", d["talk.aiff"].path, "Rivers carry more than water. They move sand, seeds and heat, and they connect places that would otherwise have little to do with each other."])
        _ = try #require(try await d.rename("talk.aiff", "talk+en.srt")?.record)
        let s = try String(contentsOf: d["talk.srt"], encoding: .utf8)
        #expect(s.hasPrefix("1\n00:00:0") && s.contains(" --> ") && s.lowercased().contains("rivers"))
        for line in s.split(separator: "\n") where !line.contains("-->") { #expect(line.count <= 42) }
    }

    @Test func silenceHasNoTranscript() async throws {
        let d = try Desk()
        try d.ffmpeg("-f lavfi -i anullsrc=r=44100:cl=mono -t 3 -c:a pcm_s16le", "quiet.wav")
        #expect(try await d.rename("quiet.wav", "quiet+en.txt")?.error == .noSpeech)
        #expect(d.names == ["quiet.txt"] || d.names == ["quiet+en.txt"])
    }

    @Test func subtitleTiming() {
        let w = (0..<40).map { Transcript.Word(text: " word\($0)\($0 % 9 == 8 ? "." : "")", start: Double($0) * 0.4, end: Double($0) * 0.4 + 0.35) }
        let cues = Transcript.cues(w)
        #expect(cues.allSatisfy { $0.end - $0.start <= 6.01 && $0.lines.count <= 2 && $0.lines.allSatisfy { $0.count <= 42 } })
        #expect(zip(cues, cues.dropFirst()).allSatisfy { $0.end <= $1.start })
        #expect(Transcript.stamp(3725.5, true) == "01:02:05,500")
    }

    @Test func markdownIsSafeHTML() {
        let h = Markdown.html("# T\n<script>alert(1)</script>\n[x](javascript:alert(1)) ![p](http://evil/p.png) **b** `<i>`", title: "<t>")
        #expect(!h.contains("<script>") && !h.contains("javascript:") && !h.contains("http://evil") && h.contains("<strong>b</strong>") && h.contains("<code>&lt;i&gt;</code>"))
    }

    @Test func csvRoundTrip() throws {
        let d = try Desk()
        try "Name;Punkte;Notiz\nLina Keller;54,5;\"sagt \"\"hallo\"\"\"\n\"Meier; Tom\";48;\"zwei\nZeilen\"\n".write(to: d["a.csv"], atomically: true, encoding: .utf8)
        let rows = try Sheet.csv(d["a.csv"])
        #expect(rows == [["Name", "Punkte", "Notiz"], ["Lina Keller", "54,5", "sagt \"hallo\""], ["Meier; Tom", "48", "zwei\nZeilen"]])
        try Sheet.write(rows, to: d["a.xlsx"])
        #expect(try Sheet.read(d["a.xlsx"]) == rows)
    }

    @Test func hostileSpreadsheets() throws {
        let d = try Desk()
        // 200,000 rows, each with one cell in the last column: refused, not padded into gigabytes.
        #expect(throws: RewarpError.tooBig) { try Sheet.read(Self.files.appendingPathComponent("hostile/pad.xlsx")) }
        try Data("PK\u{5}\u{6}".utf8 + Data(count: 18)).write(to: d["empty.xlsx"])
        #expect(throws: RewarpError.unreadable) { try Sheet.read(d["empty.xlsx"]) }
        try Data(repeating: 0x41, count: 1000).write(to: d["a.csv"])
        #expect(try Sheet.csv(d["a.csv"]).count == 1)
    }
}

private extension URL {
    var existing: URL? { FileManager.default.fileExists(atPath: path) ? self : nil }
}
