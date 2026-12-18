import AppKit
import Compression
import Foundation
import PDFKit
import WebKit

/// Slides, spreadsheets and Apple's own documents. PDFs are made from what Quick Look shows of the file (the same
/// picture Finder shows with the space bar), so no Office and no Keynote, Pages or Numbers is needed or opened.
enum Office {
    static func convert(_ input: URL, from: Format, to: Format, output: URL, progress: @escaping Progress) throws {
        let scratch = output.deletingLastPathComponent()
        switch (from, to) {
        case (.csv, .xlsx): try Sheet.write(Sheet.csv(input), to: output)
        case (.xlsx, .csv): try Sheet.csvText(Sheet.read(input)).write(to: output, atomically: false, encoding: .utf8)
        case (.csv, .pdf):
            let step = scratch.appendingPathComponent("table.html")
            try Sheet.html(Sheet.csv(input), title: input.deletingPathExtension().lastPathComponent).write(to: step, atomically: false, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: step) }
            try DocumentConverter.convertText(step, from: .html, to: .pdf, output: output, progress: progress)
        case (_, .pdf): try quickLook(input, output: output, scratch: scratch, progress: progress)
        default: throw RewarpError.unsupported(from: from, to: to)
        }
        progress(1)
    }

    /// Quick Look writes its preview into a folder: for Apple's documents one PDF per page, for Office files a web page.
    static func quickLook(_ input: URL, output: URL, scratch: URL, progress: @escaping Progress) throws {
        let folder = scratch.appendingPathComponent("quicklook", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A copy with a plain name: qlmanage goes by the ending, and the user's name may hold anything.
        let copy = folder.appendingPathComponent("file.\(input.pathExtension.lowercased())")
        try FileManager.default.copyItem(at: input, to: copy)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        p.arguments = ["-p", "-o", folder.path, copy.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        let end = Date().addingTimeInterval(90)
        while p.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); throw RewarpError.failed("quicklook") }
        progress(0.4)
        let preview = folder.appendingPathComponent("file.\(input.pathExtension.lowercased()).qlpreview", isDirectory: true)
        guard let html = try? String(contentsOf: preview.appendingPathComponent("Preview.html"), encoding: .utf8) else { throw RewarpError.unreadable }

        func read(_ n: String) -> String { (try? String(contentsOf: preview.appendingPathComponent(n), encoding: .utf8)) ?? "" }
        // The parts in the order of their tabs: Numbers names them in a script, Excel links them.
        var parts = matches(html, #"SelectSheet\(\d+, '([^'/]+)'\)"#)
        if parts.isEmpty { parts = matches(html, #"<a href="(Attachment\d+\.html)""#) }
        if parts.isEmpty { parts = ["Preview.html"] }

        let pdfs = parts.flatMap { matches(read($0), #"<img src="(Attachment\d+\.pdf)""#) }
        let doc = PDFDocument()
        if !pdfs.isEmpty, !html.contains("class=\"slide\"") {
            // Apple's documents: the pages are already there, as text and lines.
            for name in pdfs { if let d = PDFDocument(url: preview.appendingPathComponent(name)) { for i in 0..<d.pageCount { if let pg = d.page(at: i) { doc.insert(pg, at: doc.pageCount) } } } }
        } else {
            try SheetPrinter.print(parts.map { preview.appendingPathComponent($0) }, in: preview, into: doc, progress: { progress(0.4 + 0.55 * $0) })
        }
        guard doc.pageCount > 0, doc.write(to: output) else { throw RewarpError.unreadable }
    }

    static func matches(_ s: String, _ pattern: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range(at: 1), in: s).map { String(s[$0]) } }
    }
}

/// Prints Quick Look's web pages of an Office file: one PDF page per slide, one per sheet.
@MainActor final class SheetPrinter: NSObject, WKNavigationDelegate {
    nonisolated static func print(_ pages: [URL], in folder: URL, into doc: PDFDocument, progress: @escaping @Sendable (Double) -> Void) throws {
        precondition(!Thread.isMainThread)
        final class Box: @unchecked Sendable { var error: Error?; var data: [Data] = [] }
        let box = Box(), done = DispatchSemaphore(value: 0)
        let task = Task { @MainActor in
            do { box.data = try await SheetPrinter().make(pages, folder, progress) } catch { box.error = error }
            done.signal()
        }
        guard done.wait(timeout: .now() + 300) == .success else { task.cancel(); throw RewarpError.failed("pages") }
        if let e = box.error { throw e }
        for d in box.data { if let p = PDFDocument(data: d) { for i in 0..<p.pageCount { if let pg = p.page(at: i) { doc.insert(pg, at: doc.pageCount) } } } }
    }

    private var loaded: CheckedContinuation<Void, Error>?
    private var window: NSWindow?
    private var folder: URL?

    private func make(_ pages: [URL], _ folder: URL, _ progress: @Sendable (Double) -> Void) async throws -> [Data] {
        _ = NSApplication.shared
        self.folder = folder
        let c = WKWebViewConfiguration()
        c.defaultWebpagePreferences.allowsContentJavaScript = false
        c.websiteDataStore = .nonPersistent()
        let v = WKWebView(frame: NSRect(x: 0, y: 0, width: 1400, height: 1000), configuration: c)
        v.navigationDelegate = self
        let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentView = v
        window = w
        defer { window = nil }
        var out: [Data] = []
        for (n, page) in pages.enumerated() {
            // Our own copy of the page: nothing from outside the folder, and Calibri and Cambria in their twins' widths.
            guard var html = try? String(contentsOf: page, encoding: .utf8) else { continue }
            let head = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none';img-src file: data:;style-src 'unsafe-inline' file:;font-src data: file:\"><style>\(Self.faces)</style>"
            if let r = html.range(of: "<head>", options: .caseInsensitive) { html.insert(contentsOf: head, at: r.upperBound) } else { html = head + html }
            let copy = folder.appendingPathComponent("rewarp-\(n).html")
            try html.write(to: copy, atomically: false, encoding: .utf8)
            try await withCheckedThrowingContinuation { c in loaded = c; v.loadFileURL(copy, allowingReadAccessTo: folder) }
            _ = try? await v.callAsyncJavaScript("await Promise.all([...document.images].map(i=>i.decode().catch(()=>0)));return 1", contentWorld: .defaultClient)
            let found = try await v.callAsyncJavaScript(Self.measure, contentWorld: .defaultClient) as? String ?? "[]"
            var rects = (try? JSONDecoder().decode([[Double]].self, from: Data(found.utf8))) ?? []
            guard let whole = rects.popLast() else { continue }
            if rects.isEmpty { rects = [whole] }
            v.frame = NSRect(x: 0, y: 0, width: max(1400, whole[2]), height: max(200, whole[3]))
            for r in rects where r[2] > 1 && r[3] > 1 {
                let p = WKPDFConfiguration()
                p.rect = CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
                out.append(try await v.pdf(configuration: p))
            }
            progress(Double(n + 1) / Double(pages.count))
        }
        return out
    }

    /// Where each slide is, and how far a sheet reaches; the last entry is always the whole page.
    private static let measure = """
    const s=[...document.querySelectorAll('div.slide')].map(e=>{const r=e.getBoundingClientRect();return [r.x+scrollX,r.y+scrollY,r.width,r.height]});
    let R=0,B=0;for(const e of document.body.querySelectorAll('td,th,img,p,span,div')){const r=e.getBoundingClientRect();if(r.width&&r.height){R=Math.max(R,r.right+scrollX);B=Math.max(B,r.bottom+scrollY)}}
    return JSON.stringify(s.concat([[0,0,R+12,B+12]]));
    """

    private static let faces: String = {
        guard let folder = Fonts.folder else { return "" }
        return [("Calibri", "Carlito"), ("Cambria", "Caladea")].flatMap { name, twin in
            [("Regular", 400, "normal"), ("Bold", 700, "normal"), ("Italic", 400, "italic"), ("BoldItalic", 700, "italic")].compactMap { s in
                (try? Data(contentsOf: folder.appendingPathComponent("\(twin)-\(s.0).ttf"))).map { "@font-face{font-family:'\(name)';font-weight:\(s.1);font-style:\(s.2);src:url(data:font/ttf;base64,\($0.base64EncodedString()))}" }
            }
        }.joined()
    }()

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loaded?.resume(); loaded = nil }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { loaded?.resume(throwing: e); loaded = nil }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { loaded?.resume(throwing: e); loaded = nil }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { loaded?.resume(throwing: RewarpError.failed("web")); loaded = nil }
    /// Only the pages in the preview folder, never a place they point to.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url, u.isFileURL, let f = folder else { return .cancel }
        return u.standardizedFileURL.path.hasPrefix(f.standardizedFileURL.path + "/") ? .allow : .cancel
    }
}

/// A table: CSV in and out, and the few parts of an .xlsx file that hold the values.
enum Sheet {
    typealias Rows = [[String]]

    // MARK: CSV

    static func csv(_ url: URL) throws -> Rows {
        guard let d = try? Data(contentsOf: url) else { throw RewarpError.unreadable }
        guard d.count < 50_000_000 else { throw RewarpError.tooBig }
        var text = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? ""
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        guard !text.isEmpty else { throw RewarpError.unreadable }
        // The separator: whichever of , ; and tab the first line has most of outside quotes (Swiss Excel writes ;).
        let first = text.prefix { $0 != "\n" && $0 != "\r" }
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0], quoted = false
        for c in first { if c == "\"" { quoted.toggle() } else if !quoted, counts[c] != nil { counts[c]! += 1 } }
        let sep = counts.max { $0.value < $1.value || $0.value == $1.value && $0.key != "," }!.key
        var rows: Rows = [], row: [String] = [], field = "", inQuotes = false
        var it = Array(text.unicodeScalars).makeIterator(), pending: Unicode.Scalar?
        func next() -> Unicode.Scalar? { if let p = pending { pending = nil; return p }; return it.next() }
        while let c = next() {
            if inQuotes {
                if c == "\"" { if let n = next() { if n == "\"" { field.unicodeScalars.append(c) } else { inQuotes = false; pending = n } } else { inQuotes = false } }
                else { field.unicodeScalars.append(c) }
            } else if c == "\"" && field.isEmpty { inQuotes = true }
            else if Character(c) == sep { row.append(field); field = "" }
            else if c == "\n" || c == "\r" {
                if c == "\r", let n = next(), n != "\n" { pending = n }
                row.append(field); rows.append(row); row = []; field = ""
            } else { field.unicodeScalars.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        guard !rows.isEmpty else { throw RewarpError.unreadable }
        return rows
    }

    static func csvText(_ rows: Rows) -> String {
        rows.map { $0.map { f in f.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : f }.joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    static func html(_ rows: Rows, title: String) -> String {
        let width = rows.map(\.count).max() ?? 0
        func cells(_ r: [String], _ tag: String) -> String { (0..<width).map { "<\(tag)>\(Markdown.escape($0 < r.count ? r[$0] : ""))</\(tag)>" }.joined() }
        let head = rows.first.map { "<thead><tr>\(cells($0, "th"))</tr></thead>" } ?? ""
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(Markdown.escape(title))</title></head><body><table border=\"1\" cellpadding=\"3\">\(head)<tbody>"
            + rows.dropFirst().map { "<tr>\(cells($0, "td"))</tr>" }.joined() + "</tbody></table></body></html>"
    }

    // MARK: xlsx

    /// The first sheet's values as Excel last showed them: formulas give the result Excel saved with them.
    static func read(_ url: URL) throws -> Rows {
        guard let zip = Zip(url), let book = Node.parse(zip.read("xl/workbook.xml")),
              let first = book["sheets"]?.all("sheet").first else { throw RewarpError.unreadable }
        let rels = Node.parse(zip.read("xl/_rels/workbook.xml.rels"))?.all("Relationship") ?? []
        let id = first.attrs["id"] ?? ""
        var target = rels.first { $0.attrs["Id"] == id }?.attrs["Target"] ?? "worksheets/sheet1.xml"
        if target.hasPrefix("/") { target.removeFirst() } else { target = "xl/" + target }
        guard let sheet = Node.parse(zip.read(target)), let data = sheet["sheetData"] else { throw RewarpError.unreadable }
        let shared = (Node.parse(zip.read("xl/sharedStrings.xml"))?.all("si") ?? []).map(text)
        let dates = dateStyles(Node.parse(zip.read("xl/styles.xml")))
        let date1904 = book["workbookPr"]?.attrs["date1904"].map { $0 == "1" || $0 == "true" } ?? false
        // Every cell the table will hold, empty ones included: a tiny file can name cell XFD1048576.
        var rows: Rows = [], cells = 0
        func spend(_ n: Int) throws { cells += n; if cells > 5_000_000 { throw RewarpError.tooBig } }
        for (ri, r) in data.all("row").enumerated() where ri < 1_000_000 {
            let index = (r.attrs["r"].flatMap(Int.init) ?? rows.count + 1) - 1
            guard index >= rows.count, index < 1_048_576 else { continue }
            try spend(index - rows.count + 1)
            while rows.count < index { rows.append([]) }
            var row: [String] = []
            for c in r.all("c") {
                let col = c.attrs["r"].map(column) ?? row.count
                guard col < 16_384, col >= row.count else { continue }
                try spend(col - row.count + 1)
                while row.count < col { row.append("") }
                let v = c["v"]?.text ?? ""
                var s: String
                switch c.attrs["t"] {
                case "s": s = Int(v).flatMap { $0 < shared.count ? shared[$0] : nil } ?? ""
                case "inlineStr": s = c["is"].map(text) ?? ""
                case "b": s = v == "1" ? "TRUE" : "FALSE"
                case "str", "e": s = v
                default:
                    s = v
                    if let n = Double(v), let st = c.attrs["s"].flatMap(Int.init), dates.contains(st) { s = date(n, date1904) }
                }
                row.append(s)
            }
            rows.append(row)
        }
        while rows.last?.allSatisfy(\.isEmpty) == true { rows.removeLast() }
        guard !rows.isEmpty else { throw RewarpError.unreadable }
        return rows
    }

    private static func text(_ n: Node) -> String {
        if let t = n["t"] { return t.text }
        return n.all("r").compactMap { $0["t"]?.text }.joined()
    }

    private static func column(_ ref: String) -> Int {
        var n = 0
        for ch in ref.uppercased().unicodeScalars { guard ch.value >= 65, ch.value <= 90 else { break }; n = n * 26 + Int(ch.value - 64) }
        return max(0, n - 1)
    }

    /// Styles whose number format is a date: the built-in ones, or a pattern with days, months or years in it.
    private static func dateStyles(_ styles: Node?) -> Set<Int> {
        guard let styles else { return [] }
        var custom: Set<Int> = []
        for f in styles["numFmts"]?.all("numFmt") ?? [] {
            let code = (f.attrs["formatCode"] ?? "").replacingOccurrences(of: #""[^"]*""#, with: "", options: .regularExpression).lowercased()
            if code.contains("d") || code.contains("y") || code.contains("m") && !code.contains("0"), let id = f.attrs["numFmtId"].flatMap(Int.init) { custom.insert(id) }
        }
        var out: Set<Int> = []
        for (i, x) in (styles["cellXfs"]?.all("xf") ?? []).enumerated() {
            let id = x.attrs["numFmtId"].flatMap(Int.init) ?? 0
            if (14...22).contains(id) || (45...47).contains(id) || custom.contains(id) { out.insert(i) }
        }
        return out
    }

    private static func date(_ serial: Double, _ from1904: Bool) -> String {
        let base = from1904 ? 24_107.0 : 25_569.0                    // days from Excel's start to 1970
        let d = Date(timeIntervalSince1970: (serial - base) * 86_400)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = serial.truncatingRemainder(dividingBy: 1) == 0 ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm:ss"
        return f.string(from: d)
    }

    /// A plain workbook with one sheet. Numbers stay numbers, so Excel and Numbers can count with them.
    static func write(_ rows: Rows, to url: URL) throws {
        func esc(_ s: String) -> String {
            Markdown.escape(String(s.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" || $0 == "\n" || $0 == "\r" }))
        }
        func ref(_ c: Int) -> String { var c = c + 1, s = ""; while c > 0 { let m = (c - 1) % 26; s = String(UnicodeScalar(65 + m)!) + s; c = (c - 1) / 26 }; return s }
        let number = try NSRegularExpression(pattern: #"^-?(0|[1-9]\d{0,14})(\.\d+)?([eE][-+]?\d+)?$"#)
        var xml = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
        for (r, row) in rows.enumerated() {
            xml += "<row r=\"\(r + 1)\">"
            for (c, v) in row.enumerated() where !v.isEmpty {
                let at = "\(ref(c))\(r + 1)"
                if number.firstMatch(in: v, range: NSRange(location: 0, length: (v as NSString).length)) != nil { xml += "<c r=\"\(at)\"><v>\(v)</v></c>" }
                else { xml += "<c r=\"\(at)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(esc(v))</t></is></c>" }
            }
            xml += "</row>"
        }
        xml += "</sheetData></worksheet>"
        let files: [(String, String)] = [
            ("[Content_Types].xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#),
            ("_rels/.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#),
            ("xl/workbook.xml", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#),
            ("xl/worksheets/sheet1.xml", xml),
        ]
        try ZipWriter.write(files.map { ($0.0, Data($0.1.utf8)) }, to: url)
    }
}

/// Writes a zip with stored (not packed) entries: all a small workbook needs, and nothing to get wrong.
enum ZipWriter {
    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func crc32(_ d: Data) -> UInt32 { ~d.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) } }

    static func write(_ files: [(String, Data)], to url: URL, pack: Bool = false) throws {
        var out = Data(), central = Data()
        func u16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8 & 0xFF)) }
        func u32(_ v: UInt32, _ d: inout Data) { u16(Int(v & 0xFFFF), &d); u16(Int(v >> 16), &d) }
        for (name, data) in files {
            let n = Data(name.utf8), crc = crc32(data), at = UInt32(out.count)
            let packed = pack ? deflate(data) : nil, body = packed ?? data, method = packed == nil ? 0 : 8
            u32(0x0403_4b50, &out); u16(20, &out); u16(0x0800, &out); u16(method, &out); u16(0, &out); u16(0x21, &out)
            u32(crc, &out); u32(UInt32(body.count), &out); u32(UInt32(data.count), &out); u16(n.count, &out); u16(0, &out)
            out.append(n); out.append(body)
            u32(0x0201_4b50, &central); u16(20, &central); u16(20, &central); u16(0x0800, &central); u16(method, &central); u16(0, &central); u16(0x21, &central)
            u32(crc, &central); u32(UInt32(body.count), &central); u32(UInt32(data.count), &central); u16(n.count, &central)
            u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central); u32(0, &central); u32(at, &central)
            central.append(n)
        }
        let start = UInt32(out.count)
        out.append(central)
        u32(0x0605_4b50, &out); u16(0, &out); u16(0, &out); u16(files.count, &out); u16(files.count, &out)
        u32(UInt32(central.count), &out); u32(start, &out); u16(0, &out)
        guard out.count < 0xFFFF_FFFF else { throw RewarpError.failed("zip") }
        try out.write(to: url)
    }

    /// Raw deflate, as zip wants it; nil when packing gains nothing (pictures are packed already).
    private static func deflate(_ d: Data) -> Data? {
        guard d.count > 64 else { return nil }
        var out = Data(count: d.count)
        let n = out.withUnsafeMutableBytes { o in d.withUnsafeBytes { i in
            compression_encode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, d.count, i.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
        } }
        guard n > 0, n < d.count - 16 else { return nil }
        return out.prefix(n)
    }
}
