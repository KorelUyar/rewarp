import Foundation
import PDFKit
import Testing
@testable import RewarpCore

/// Word files → PDF. The files are invented; make-word-files.py made them.
@Suite(.serialized) struct WordTests {
    private func file(_ n: String) -> URL { Bundle.module.url(forResource: "Files/\(n)", withExtension: "docx")! }

    private func pdf(_ source: URL, _ from: Format = .docx) async throws -> PDFDocument {
        let dir = URL(fileURLWithPath: "/private/tmp/rewarp-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let out = dir.appendingPathComponent("a.pdf")
        _ = try await Converter.convert(source, from: from, to: .pdf, mods: Modifiers(), output: out) { _ in }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["a.pdf"])      // no steps left behind
        return try #require(PDFDocument(data: try Data(contentsOf: out)))
    }
    private func text(_ d: PDFDocument, _ page: Int) -> String { d.page(at: page)?.string ?? "" }

    @Test func headersNumbersAndFootnotesStandOnTheirPage() async throws {
        let d = try await pdf(file("paper"))
        #expect(d.pageCount == 5)
        #expect(!text(d, 0).contains("Geography, class 3b\n") || !text(d, 0).contains("Page 1"))      // the first page has its own, empty header
        for i in 1..<5 { #expect(text(d, i).contains("Page \(i + 1) of 5")); #expect(text(d, i).contains("The Aare in spring")) }
        #expect(text(d, 2).contains("Field notes, March 2026."))
        #expect(!text(d, 3).contains("Field notes, March 2026."))
        #expect(text(d, 3).contains("1921–1930"))
    }

    @Test func aLongTableRepeatsItsHeading() async throws {
        let d = try await pdf(file("table"))
        #expect(d.pageCount == 3)
        for i in 0..<3 { #expect(text(d, i).contains("Place")) }
        let all = (0..<3).map { text(d, $0) }.joined(separator: "\n")
        for n in 1...95 { #expect(all.components(separatedBy: "Member \(n)\n").count <= 2); #expect(all.contains("Member \(n)")) }       // each once
        #expect(text(d, 0).contains("Honorary member since 2004") && text(d, 2).contains("Checked in May."))
    }

    @Test func everyPartKeepsItsPaper() async throws {
        let d = try await pdf(file("landscape"))
        #expect((0..<3).map { let b = d.page(at: $0)!.bounds(for: .mediaBox); return b.width > b.height } == [false, true, false])
    }

    @Test func linksChangesAndOtherScripts() async throws {
        let d = try await pdf(file("notes")), s = text(d, 0)
        #expect(d.page(at: 0)!.annotations.compactMap(\.url?.host) == ["example.com"])
        #expect(s.contains("added words") && !s.contains("deleted words"))
        #expect(s.contains("你好") && s.contains("Grüezi"))
        #expect(text(d, 1).contains("After a page break inside a paragraph."))
    }

    @Test func olderKindsStillBecomePages() async throws {
        let d = try Desk(); try Data("Grüezi\n\nZweite Zeile".utf8).write(to: d["a.txt"])
        #expect(try await d.rename("a.txt", "a.pdf")?.record != nil)
        let p = try #require(PDFDocument(url: d["a.pdf"]))
        #expect(text(p, 0).contains("Zweite Zeile"))
    }

    // MARK: bad files

    /// A Word file with this body, zipped by the system's own tool.
    private func word(_ body: String, rels: String = "", head: String = "", in d: Desk) throws -> URL {
        let dir = d.dir.appendingPathComponent("w"), fm = FileManager.default
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir.appendingPathComponent("word/_rels"), withIntermediateDirectories: true)
        let ns = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:wp=\"x:wp\" xmlns:a=\"x:a\" xmlns:pic=\"x:pic\""
        try Data("<?xml version=\"1.0\"?>\(head)<w:document \(ns)><w:body>\(body)</w:body></w:document>".utf8).write(to: dir.appendingPathComponent("word/document.xml"))
        try Data("<Relationships>\(rels)</Relationships>".utf8).write(to: dir.appendingPathComponent("word/_rels/document.xml.rels"))
        let out = d["x.docx"]; try? fm.removeItem(at: out)
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/zip"); p.currentDirectoryURL = dir; p.arguments = ["-qr", out.path, "word"]
        try p.run(); p.waitUntilExit()
        return out
    }

    @Test func nothingFromTheFileBecomesCode() async throws {
        let d = try Desk()
        let evil = "\"><script>document.title=1</script><img src=http://127.0.0.1:9/x>"
        let e = evil.replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
        let pic = "<w:drawing><wp:inline><wp:extent cx=\"900000\" cy=\"900000\"/><a:graphic><a:graphicData><pic:pic><pic:blipFill><a:blip r:embed=\"rId9\"/></pic:blipFill></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing>"
        let f = try word("<w:p><w:pPr><w:jc w:val=\"\(e)\"/><w:tabs><w:tab w:val=\"\(e)\" w:leader=\"\(e)\" w:pos=\"900\"/></w:tabs><w:shd w:val=\"clear\" w:fill=\"\(e)\"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii=\"\(e)\"/><w:color w:val=\"\(e)\"/><w:highlight w:val=\"\(e)\"/></w:rPr><w:tab/><w:t>\(e)</w:t>\(pic)</w:r><w:hyperlink r:id=\"rId8\"><w:r><w:t>run</w:t></w:r></w:hyperlink></w:p>",
                         rels: "<Relationship Id=\"rId9\" Type=\"x/image\" Target=\"http://127.0.0.1:9/a.png\" TargetMode=\"External\"/><Relationship Id=\"rId8\" Type=\"x/hyperlink\" Target=\"javascript:alert(1)\" TargetMode=\"External\"/>", in: d)
        let w = try #require(WordDocument(f)), html = w.parts.map(\.html).joined() + w.css
        #expect(!html.contains("<script") && !html.contains("<img") && !html.contains("javascript:"))
        let p = try await pdf(f)
        #expect(text(p, 0).contains("<script>document.title=1</script>"))       // it is text, and shown as text
        #expect(p.page(at: 0)!.annotations.isEmpty)
    }

    @Test func refusesTricks() async throws {
        let d = try Desk()
        let laughs = try word("<w:p><w:r><w:t>&b;</w:t></w:r></w:p>", head: "<!DOCTYPE x [<!ENTITY a \"ha\"><!ENTITY b \"&a;&a;\">]>", in: d)
        await #expect(throws: RewarpError.unreadable) { try await pdf(laughs) }
        let deep = try word(String(repeating: "<w:tbl><w:tr><w:tc>", count: 5000) + String(repeating: "</w:tc></w:tr></w:tbl>", count: 5000), in: d)
        await #expect(throws: RewarpError.unreadable) { try await pdf(deep) }
        // Claims more than it holds.
        var b = try Data(contentsOf: try word("<w:p/>", in: d))
        let at = try #require(b.range(of: Data([0x50, 0x4B, 1, 2]))).lowerBound
        b.replaceSubrange(at + 24..<at + 28, with: [0xFF, 0xFF, 0xFF, 0x7F]); try b.write(to: d["big.docx"])
        #expect(WordDocument(d["big.docx"]) == nil)
        for n in [0, 10, 60, b.count / 2, b.count - 3] { try b.prefix(n).write(to: d["cut.docx"]); #expect(WordDocument(d["cut.docx"]) == nil) }
        // With a password a Word file is something else inside.
        try Data([0xD0, 0xCF, 0x11, 0xE0] + [UInt8](repeating: 0, count: 600)).write(to: d["p.docx"])
        await #expect(throws: RewarpError.protected) { try await pdf(d["p.docx"]) }
    }

    @Test func absurdNumbersDoNotHurt() async throws {
        let d = try Desk()
        let f = try word("<w:p><w:pPr><w:ind w:left=\"99999999999\" w:hanging=\"-1e300\"/><w:spacing w:line=\"-5\" w:before=\"nan\"/><w:numPr><w:ilvl w:val=\"99\"/><w:numId w:val=\"7\"/></w:numPr></w:pPr><w:r><w:rPr><w:sz w:val=\"1e308\"/></w:rPr><w:t>a</w:t></w:r></w:p><w:tbl><w:tblGrid><w:gridCol w:w=\"-9\"/></w:tblGrid><w:tr><w:trPr><w:gridBefore w:val=\"1e8\"/></w:trPr><w:tc><w:tcPr><w:gridSpan w:val=\"999999\"/></w:tcPr><w:p><w:r><w:t>cell</w:t></w:r></w:p></w:tc></w:tr></w:tbl><w:sectPr><w:pgSz w:w=\"1\" w:h=\"inf\"/><w:pgMar w:top=\"999999\" w:left=\"-5\"/><w:cols w:num=\"1e9\"/></w:sectPr>", in: d)
        #expect(try await pdf(f).pageCount >= 1)
    }
}
