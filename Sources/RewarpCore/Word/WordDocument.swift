import Foundation

/// Reads a .docx and writes it as pages of HTML that look like Word's: own page size and margins, styles, lists,
/// tables, pictures, headers and footers, footnotes. Pagination and drawing is PagePrinter's work.
final class WordDocument {
    /// Pages of one size, with what stands around the text.
    struct Part {
        var width = 595.3, height = 841.9, top = 72.0, bottom = 72.0, left = 72.0, right = 72.0, header = 35.4, footer = 35.4
        var html = ""
        /// Placed against the paper on the first page, not against the text.
        var paper = ""
        var titlePage = false
        var start: Int?, numbers = "decimal"
        var headers: [String: String] = [:], footers: [String: String] = [:]      // kind → part name
    }

    private(set) var parts: [Part] = []
    private(set) var notes: [Int: String] = [:]
    let fonts = Fonts()
    private(set) var evenOdd = false
    private var classes: [String: String] = [:], classOrder: [String] = []

    private let zip: Zip, main: String
    private var rels: [String: [String: (target: String, outside: Bool)]] = [:]
    private var theme: [String: String] = [:]
    private struct Style { let base: String?, para: ParaLook, run: RunLook, node: Node }
    private var styles: [String: Style] = [:], plain: String?
    private var runBase = RunLook(), paraBase = ParaLook()
    private var lists: [String: (levels: [Int: Node], key: String, starts: [Int: Int])] = [:], counts: [String: [Int]] = [:]
    private var footnotes: [String: Node] = [:], endnotes: [String: Node] = [:], noteCount = 0
    private var tabStep = 36.0, modern = true

    /// Where we are while writing.
    private struct Place {
        var part: String, table = TableLook(), page: (number: String, total: String)? = nil, width: Double
        var geometry = Part(), firstPage = false
    }
    private struct TableLook { var run = RunLook(), para = ParaLook() }
    private var paper = ""
    private let unsaid: (Double, Double)?

    /// `paper`: the page for files that don't say one (Apple's converter writes US Letter then).
    init?(_ url: URL, paper: (Double, Double)? = nil) {
        unsaid = paper
        guard let z = Zip(url) else { return nil }
        zip = z
        let top = Self.relations(z, "")
        main = top.values.first { $0.kind == "officeDocument" }.map { Self.resolve("", $0.target) } ?? "word/document.xml"
        guard let body = Node.parse(z.read(main))?["body"] else { return nil }
        let own = Self.relations(z, main)
        rels[main] = own.mapValues { ($0.target, $0.outside) }
        func file(_ kind: String) -> Node? { own.values.first { $0.kind == kind }.flatMap { Node.parse(z.read(Self.resolve(main, $0.target))) } }
        readTheme(file("theme")); readStyles(file("styles")); readLists(file("numbering"))
        if let s = file("settings") {
            evenOdd = s.on("evenAndOddHeaders") ?? false
            tabStep = max(4, (s["defaultTabStop"]?.num("val") ?? 720) / 20)
            modern = (s["compat"]?.all("compatSetting").first { $0.attrs["name"] == "compatibilityMode" }?.num("val") ?? 12) >= 15
        }
        for n in file("footnotes")?.kids ?? [] where n.attrs["type"] == nil { footnotes[n.attrs["id"] ?? ""] = n }
        for n in file("endnotes")?.kids ?? [] where n.attrs["type"] == nil { endnotes[n.attrs["id"] ?? ""] = n }
        write(body)
    }

    /// Everything a page needs to show this document's HTML.
    var css: String { fonts.faces + classOrder.joined() }

    // MARK: package

    private static func relations(_ z: Zip, _ part: String) -> [String: (target: String, kind: String, outside: Bool)] {
        let i = part.lastIndex(of: "/").map { part.index(after: $0) } ?? part.startIndex
        var r: [String: (String, String, Bool)] = [:]
        for n in Node.parse(z.read(part[..<i] + "_rels/" + part[i...] + ".rels"))?.kids ?? [] {
            guard let id = n.attrs["Id"], let t = n.attrs["Target"] else { continue }
            r[id] = (t, (n.attrs["Type"] ?? "").split(separator: "/").last.map(String.init) ?? "", n.attrs["TargetMode"] == "External")
        }
        return r
    }

    private static func resolve(_ from: String, _ target: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var p = from.split(separator: "/").dropLast().map(String.init)
        for c in target.split(separator: "/") { if c == ".." { _ = p.popLast() } else if c != "." { p.append(String(c)) } }
        return p.joined(separator: "/")
    }

    private func relation(_ id: String?, _ part: String) -> (target: String, outside: Bool)? {
        guard let id else { return nil }
        if rels[part] == nil { rels[part] = Self.relations(zip, part).mapValues { ($0.target, $0.outside) } }
        return rels[part]?[id]
    }

    // MARK: theme, styles, lists

    private func readTheme(_ t: Node?) {
        guard let e = t?["themeElements"] else { return }
        for (k, n) in [("major", "majorFont"), ("minor", "minorFont")] { theme[k] = e["fontScheme"]?[n]?["latin"]?.attrs["typeface"].flatMap { $0.isEmpty ? nil : $0 } }
        for c in e["clrScheme"]?.kids ?? [] { theme[c.name] = c["srgbClr"]?.val ?? c["sysClr"]?.attrs["lastClr"] }
        for (a, b) in ["text1": "dk1", "dark1": "dk1", "tx1": "dk1", "background1": "lt1", "light1": "lt1", "bg1": "lt1", "text2": "dk2", "dark2": "dk2", "tx2": "dk2", "background2": "lt2", "light2": "lt2", "bg2": "lt2", "hyperlink": "hlink"] { theme[a] = theme[b] }
    }

    private func readStyles(_ s: Node?) {
        runBase = RunLook(s?["docDefaults"]?["rPrDefault"]?["rPr"], theme); paraBase = ParaLook(s?["docDefaults"]?["pPrDefault"]?["pPr"])
        for n in s?.all("style") ?? [] {
            guard let id = n.attrs["styleId"] else { continue }
            styles[id] = Style(base: n["basedOn"]?.val, para: ParaLook(n["pPr"]), run: RunLook(n["rPr"], theme), node: n)
            if n.attrs["type"] == "paragraph", ["1", "true", "on"].contains(n.attrs["default"] ?? "") { plain = id }
        }
        runBase.size = runBase.size ?? 10; runBase.font = runBase.font ?? "Times New Roman"
    }

    /// The style and what it is based on, nearest first.
    private func chain(_ id: String?) -> [Style] {
        var r: [Style] = [], at = id, seen: Set<String> = []
        while let i = at, seen.insert(i).inserted, let s = styles[i] { r.append(s); at = s.base }
        return r
    }

    private func readLists(_ n: Node?) {
        guard let n else { return }
        var abstract: [String: Node] = [:]
        for a in n.all("abstractNum") { abstract[a.attrs["abstractNumId"] ?? ""] = a }
        for k in n.all("num") {
            guard let id = k.attrs["numId"], let key = k["abstractNumId"]?.val, var a = abstract[key] else { continue }
            // A list that only points to a list style.
            if let link = a["numStyleLink"]?.val, let real = abstract.values.first(where: { $0["styleLink"]?.val == link }) { a = real }
            var levels: [Int: Node] = [:], starts: [Int: Int] = [:]
            for l in a.all("lvl") { if let i = l.num("ilvl") { levels[Int(i)] = l } }
            for o in k.all("lvlOverride") {
                guard let i = o.num("ilvl").map({ Int($0) }) else { continue }
                if let l = o["lvl"] { levels[i] = l }
                if let s = o["startOverride"]?.num("val") { starts[i] = Int(s) }
            }
            lists[id] = (levels, starts.isEmpty ? "a" + key : "n" + id, starts)
        }
    }

    /// The list's own number or bullet for this paragraph, and it counts on.
    private func label(_ num: String, _ level: Int) -> (text: String, node: Node)? {
        guard let l = lists[num], let n = l.levels[level] else { return nil }
        func start(_ i: Int) -> Int { l.starts[i] ?? l.levels[i]?["start"]?.num("val").map { Int($0) } ?? 1 }
        var c = counts[l.key] ?? (0..<9).map { start($0) - 1 }
        for i in 0..<level where c[i] < start(i) { c[i] = start(i) }
        c[level] += 1
        for i in (level + 1)..<9 where i < 9 { c[i] = start(i) - 1 }
        counts[l.key] = c
        let text = n["lvlText"]?.val ?? ""
        if n["numFmt"]?.val == "bullet" { return (Self.symbols(text, n["rPr"]?["rFonts"]?.attrs["ascii"]), n) }
        if n["numFmt"]?.val == "none" { return ("", n) }
        var s = text
        for i in 0..<9 where s.contains("%\(i + 1)") { s = s.replacingOccurrences(of: "%\(i + 1)", with: Self.number(c[i], n.on("isLgl") == true ? "decimal" : l.levels[i]?["numFmt"]?.val ?? "decimal")) }
        return (s, n)
    }

    static func number(_ n: Int, _ format: String) -> String {
        switch format {
        case "lowerLetter", "upperLetter":
            guard n > 0, n < 2000 else { return "\(n)" }
            let s = String(repeating: Character(UnicodeScalar(UInt8(97 + (n - 1) % 26))), count: (n - 1) / 26 + 1)
            return format == "lowerLetter" ? s : s.uppercased()
        case "lowerRoman", "upperRoman":
            guard n > 0, n < 4000 else { return "\(n)" }
            var r = "", k = n
            for (v, t) in [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] { while k >= v { r += t; k -= v } }
            return format == "lowerRoman" ? r : r.uppercased()
        case "decimalZero": return n < 10 ? "0\(n)" : "\(n)"
        case "none": return ""
        default: return "\(n)"
        }
    }

    /// Letters of the old symbol fonts as the characters they look like.
    private static func symbols(_ s: String, _ font: String?) -> String {
        let wing = (font ?? "").lowercased().contains("wingdings")
        let w: [UInt32: String] = [0xA7: "▪", 0xD8: "➢", 0xFC: "✓", 0xFE: "☑", 0xA8: "☐", 0x6F: "☐", 0x71: "❑", 0x6E: "■", 0x6C: "●", 0x75: "◆", 0x76: "❖", 0xE0: "→", 0xE8: "➔", 0x4A: "☺", 0xFB: "✗", 0x9F: "•"]
        let y: [UInt32: String] = [0xB7: "•", 0xD7: "⋅", 0xAE: "→", 0xB0: "°", 0xB1: "±", 0xB3: "≥", 0xA3: "≤", 0xB9: "≠", 0x2D: "−", 0x6D: "μ", 0x61: "α", 0x62: "β", 0x67: "γ", 0x64: "δ", 0x44: "Δ", 0x57: "Ω", 0x70: "π", 0x73: "σ"]
        guard wing || s.unicodeScalars.contains(where: { (0xF000...0xF0FF).contains($0.value) }) else { return s }
        return s.unicodeScalars.map { c in
            let v = (0xF000...0xF0FF).contains(c.value) ? c.value - 0xF000 : c.value
            return (wing ? w[v] : y[v]) ?? (v < 0x20 || v > 0x7E || wing ? "•" : String(UnicodeScalar(v)!))
        }.joined()
    }

    // MARK: sections

    private func write(_ body: Node) {
        var kids: [Node] = [], sections: [(Node?, [Node])] = []
        for k in flat(body.kids) {
            if k.name == "sectPr" { sections.append((k, kids)); kids = []; continue }
            kids.append(k)
            if k.name == "p", let s = k["pPr"]?["sectPr"] { sections.append((s, kids)); kids = [] }
        }
        if !kids.isEmpty || sections.isEmpty { sections.append((nil, kids)) }
        for (s, kids) in sections {
            var p = Part()
            let last = parts.last
            p.headers = last?.headers ?? [:]; p.footers = last?.footers ?? [:]       // not said = as before
            if let z = s?["pgSz"] { p.width = min(3000, max(72, (z.num("w") ?? 11906) / 20)); p.height = min(3000, max(72, (z.num("h") ?? 16838) / 20)) }
            if let f = unsaid, p.width == 612, p.height == 792 { (p.width, p.height) = f }
            if let m = s?["pgMar"] {
                p.top = abs(m.num("top") ?? 1440) / 20; p.bottom = abs(m.num("bottom") ?? 1440) / 20
                p.left = max(0, (m.num("left") ?? 1440) + (m.num("gutter") ?? 0)) / 20; p.right = max(0, m.num("right") ?? 1440) / 20
                p.header = max(0, m.num("header") ?? 708) / 20; p.footer = max(0, m.num("footer") ?? 708) / 20
            }
            if p.left + p.right > p.width - 36 { p.left = 36; p.right = min(36, p.width / 4) }
            if p.top + p.bottom > p.height - 36 { p.top = 36; p.bottom = min(36, p.height / 4) }
            for h in s?.kids ?? [] where h.name == "headerReference" || h.name == "footerReference" {
                guard let r = relation(h.attrs["id"], main), !r.outside else { continue }
                let kind = h.attrs["type"] ?? "default", f = Self.resolve(main, r.target)
                if h.name == "headerReference" { p.headers[kind] = f } else { p.footers[kind] = f }
            }
            p.titlePage = s?.on("titlePg") ?? false
            p.start = s?["pgNumType"]?.num("start").map { Int($0) }; p.numbers = s?["pgNumType"]?.attrs["fmt"] ?? "decimal"
            let cols = max(1, min(8, Int(s?["cols"]?.num("num") ?? 1))), gap = (s?["cols"]?.num("space") ?? 720) / 20
            let goesOn = last != nil && s?["type"]?.val == "continuous" && last!.width == p.width && last!.height == p.height
            let width = (p.width - p.left - p.right - gap * Double(cols - 1)) / Double(cols)
            paper = ""
            var html = blocks(kids, Place(part: main, width: width, geometry: p, firstPage: !goesOn))
            if cols > 1 { html = "<div style=\"column-count:\(cols);column-gap:\(u(gap))\">\(html)</div>" }
            if goesOn { parts[parts.count - 1].html += html } else { p.html = html; p.paper = paper; parts.append(p) }
        }
    }

    /// Header or footer of one page. Pieces that stand against the paper come separately.
    func around(_ file: String, page: Int, total: Int, in p: Part) -> (html: String, paper: String) {
        guard let n = Node.parse(zip.read(file)) else { return ("", "") }
        paper = ""
        let saved = counts
        let h = blocks(flat(n.kids), Place(part: file, page: (Self.number(page, p.numbers), "\(total)"), width: p.width - p.left - p.right, geometry: p, firstPage: true))
        counts = saved
        return (h, paper)
    }

    // MARK: blocks

    /// Content controls and kept insertions are just their content; of two ways to say a thing the newer one counts.
    private func flat(_ kids: [Node]) -> [Node] {
        kids.flatMap { k -> [Node] in
            switch k.name {
            case "sdt": return flat(k["sdtContent"]?.kids ?? [])
            case "customXml", "smartTag", "ins", "moveTo": return flat(k.kids)
            case "AlternateContent": return flat((k["Choice"] ?? k["Fallback"])?.kids ?? [])
            default: return [k]
            }
        }
    }

    private func look(_ p: Node, _ place: Place) -> ParaLook {
        let own = ParaLook(p["pPr"]), ch = chain(own.style ?? plain)
        let style = ch.map(\.para).reduce(ParaLook()) { $0.over($1) }
        let under = style.over(place.table.para).over(paraBase)
        let all = own.over(under)
        guard let num = all.num, num != "0", let l = lists[num]?.levels[all.level ?? 0] else { return all }
        let list = ParaLook(l["pPr"])
        return own.num != nil ? own.over(list).over(under) : own.over(style).over(list).over(place.table.para).over(paraBase)
    }

    private func blocks(_ kids: [Node], _ place: Place, tail: UnsafeMutablePointer<Double>? = nil) -> String {
        var out = "", after = 0.0, before: ParaLook?
        let looks = kids.map { $0.name == "p" ? look($0, place) : nil }
        func boxed(_ a: ParaLook?, _ b: ParaLook?) -> Bool {
            guard let a, let b, !a.borders.isEmpty, a.left ?? 0 == b.left ?? 0, a.right ?? 0 == b.right ?? 0 else { return false }
            return a.borders.mapValues(\.attrs) == b.borders.mapValues(\.attrs)
        }
        for (i, k) in kids.enumerated() {
            if k.name == "p", let l = looks[i] {
                let same = l.contextual == true && before != nil && before!.style == l.style
                let auto = l.autoBefore == true || before?.autoAfter == true, list = l.num != nil && l.num != "0" && before?.num == l.num
                let gap = same || (auto && list) ? 0 : auto && before != nil ? max(after, l.before ?? 0) : after + (l.autoBefore == true ? 0 : l.before ?? 0)
                out += paragraph(k, l, gap, place, joined: (boxed(before, l), boxed(l, i + 1 < kids.count ? looks[i + 1] : nil)))
                let next = i + 1 < kids.count ? looks[i + 1] : nil
                after = l.contextual == true && next != nil && next!.style == l.style ? 0 : l.after ?? 0
                before = l
            } else if k.name == "tbl" { out += table(k, after, place); after = 0; before = nil }
            else if k.name == "oMathPara" || k.name == "oMath" { out += "<div class=\"p mb\">\(MathText.html(k, true))</div>" }
        }
        tail?.pointee = after
        return out
    }

    /// One short class per look keeps the page small.
    private func cls(_ css: String) -> String {
        if let c = classes[css] { return c }
        let c = "c\(classes.count)"
        classes[css] = c; classOrder.append(".\(c){\(css)}")
        return c
    }

    static func border(_ n: Node?) -> String? {
        guard let n, let v = n.val else { return nil }
        if v == "nil" || v == "none" { return "none" }
        let w = max(0.25, min(12, (n.num("sz") ?? 4) / 8)), c = n.attrs["color"].flatMap(RunLook.hex) ?? "#000"
        let style = v == "double" || v == "triple" ? "double" : v.hasPrefix("dot") ? "dotted" : v.hasPrefix("dash") ? "dashed" : "solid"
        return "\(u(style == "double" ? w * 3 : w)) \(style) \(c)"
    }

    private func paragraph(_ p: Node, _ l: ParaLook, _ gap: Double, _ place: Place, joined: (Bool, Bool)) -> String {
        let base = chain(l.style ?? plain).map(\.run).reduce(RunLook()) { $0.over($1) }.over(place.table.run).over(runBase)
        var w = Inline(place: place, base: base)
        let mark = RunLook(p["pPr"]?["rPr"], theme)
        var start = ""
        if let num = l.num, num != "0", let t = label(num, l.level ?? 0) {
            // The mark of the paragraph and the list say how the number looks; underlines stay with the text.
            var r = RunLook(t.node["rPr"], theme).over(mark).over(base)
            if t.node["numFmt"]?.val == "bullet", (r.font ?? "").lowercased().contains(where: { $0 == "w" || $0 == "y" }) { r.font = base.font }
            r.underline = nil
            let suffix = t.node["suff"]?.val ?? "tab"
            if !t.text.isEmpty { start = "<span class=\"\(cls(r.css(fonts)))\">\(t.text.escaped)</span>\(suffix == "tab" ? Inline.tab : suffix == "space" ? " " : "")" }
            else if suffix == "tab" { start = Inline.tab }
            w.sizes.append((r.size ?? 10, r.font))
            if !start.isEmpty { w.hasTab = w.hasTab || suffix == "tab" }
        }
        inline(flat(p.kids), RunLook(), &w)

        let empty = w.pieces.allSatisfy(\.isEmpty) && start.isEmpty
        // The line is as high as what stands on it, not as the style would have it.
        let end = mark.over(base)
        let size = (empty ? end.size : w.sizes.map(\.0).min()) ?? base.size ?? 10
        let font = (empty ? end.font : w.sizes.first?.1) ?? base.font ?? ""
        var css = "font-size:\(u(size));font-family:\(fonts.css(font));"
        let normal = fonts.line(font), n = l.line ?? 240
        switch l.rule ?? "auto" {
        case "exact": css += "line-height:\(u(n / 20));"
        case "atLeast": css += "line-height:\(u(max(n / 20, normal * (w.sizes.map(\.0).max() ?? size))));"
        default: css += String(format: "line-height:%.4f;", normal * max(0.1, n / 240))
        }
        let rtl = l.bidi == true
        switch l.align ?? "" {
        case "center": css += "text-align:center;"
        case "right", "end": css += "text-align:\(rtl && l.align == "right" ? "left" : "end");"
        case "both", "distribute", "lowKashida", "mediumKashida", "highKashida": css += "text-align:justify;"
        default: css += "text-align:start;"
        }
        if rtl { css += "direction:rtl;" }
        let left = l.left ?? 0, right = l.right ?? 0, first = l.first ?? 0
        var pad = ["left": 0.0, "right": 0.0]
        for side in ["top", "left", "bottom", "right"] {
            guard let b = l.borders[side], let line = Self.border(b), line != "none" else { continue }
            let space = min(31, b.num("space") ?? 0), width = min(12, (b.num("sz") ?? 4) / 8)
            if side == "top", joined.0 || (side == "bottom" && joined.1) { continue }
            if side == "bottom", joined.1 { continue }
            css += "border-\(side):\(line);padding-\(side):\(u(space));"
            if pad[side] != nil { pad[side] = space + width }
        }
        css += "margin-\(rtl ? "right" : "left"):\(u(left - pad["left"]!));margin-\(rtl ? "left" : "right"):\(u(right - pad["right"]!));"
        if let s = l.shade { css += "background:\(s);" }
        if l.keepLines == true { css += "break-inside:avoid;" }
        if l.widow == false { css += "orphans:1;widows:1;" }
        let keep = l.keepNext == true ? " kn" : ""

        var out = "", pieces = w.pieces
        // «Page break» as the last thing in a paragraph: nothing of it is on the new page.
        var trailing = false
        if pieces.count > 1, pieces.last!.isEmpty { pieces.removeLast(); trailing = true }
        for (i, piece) in pieces.enumerated() {
            var c = css
            if i == 0 { c += "margin-top:\(u(gap));text-indent:\(u(first));" }
            var attrs = ""
            if w.hasTab {
                let stops = (l.tabs ?? []).filter { $0.kind != "clear" && $0.kind != "bar" }.sorted { $0.pos < $1.pos }.prefix(60).map { "\($0.pos * 1.25):\($0.kind.filter(\.isLetter)):\($0.leader.filter(\.isLetter))" }
                attrs = " data-i=\"\((left) * 1.25)\" data-d=\"\(tabStep * 1.25)\" data-s=\"\(stops.joined(separator: ";"))\""
            }
            let brk = i > 0 || l.breakBefore == true ? (i > 0 && w.columns.contains(i) ? " cb" : " brk") : ""
            let text = (i == 0 ? start : "") + piece
            if text.isEmpty, i == 0, pieces.count > 1 || trailing { if brk.isEmpty { continue } }      // only a page break in it
            out += "<div class=\"p \(cls(c))\(keep)\(brk)\(w.floats ? " fl" : "")\"\(attrs)>\(text.isEmpty ? "&#8203;" : text)</div>"
        }
        if trailing { out += "<div class=\"brk\"></div>" }
        return out
    }

    // MARK: runs

    private struct Inline {
        static let tab = "<span class=\"t\"></span>"
        let place: Place, base: RunLook
        var pieces = [""]                          // a page break starts a new one
        var columns: Set<Int> = []                 // pieces that start a column, not a page
        var sizes: [(Double, String?)] = []
        var hasTab = false, floats = false
        var fields: [(code: String, result: Bool, replaced: Bool)] = []
        mutating func add(_ s: String) { pieces[pieces.count - 1] += s }
    }

    private func inline(_ kids: [Node], _ extra: RunLook, _ w: inout Inline) {
        for k in kids {
            switch k.name {
            case "r": run(k, extra, &w)
            case "hyperlink":
                let r = relation(k.attrs["id"], w.place.part)
                if let t = r?.target, r?.outside == true, let s = URL(string: t)?.scheme?.lowercased(), ["http", "https", "mailto"].contains(s) {
                    w.add("<a href=\"\(t.escaped)\">"); let at = w.pieces.count
                    inline(flat(k.kids), extra, &w)
                    if w.pieces.count == at { w.add("</a>") }
                } else { inline(flat(k.kids), extra, &w) }
            case "fldSimple":
                if let v = page(k.attrs["instr"] ?? "", w.place) { run(Node("r"), extra, &w, text: v, like: k.find("rPr")) } else { inline(flat(k.kids), extra, &w) }
            case "oMath", "oMathPara": w.add(MathText.html(k, k.name == "oMathPara")); w.sizes.append((w.base.size ?? 11, w.base.font))
            default: break
            }
        }
    }

    private func page(_ code: String, _ place: Place) -> String? {
        guard let p = place.page else { return nil }
        switch code.split(separator: " ").first?.uppercased() {
        case "PAGE": return p.number
        case "NUMPAGES", "SECTIONPAGES": return p.total
        default: return nil
        }
    }

    private func run(_ r: Node, _ extra: RunLook, _ w: inout Inline, text: String? = nil, like: Node? = nil) {
        let pr = like ?? r["rPr"]
        let own = RunLook(pr, theme).over(extra)
        let l = own.over(chain(pr?["rStyle"]?.val).map(\.run).reduce(RunLook()) { $0.over($1) }).over(w.base)
        var s = ""
        func flush(_ w: inout Inline) { if !s.isEmpty { w.add("<span class=\"\(cls(l.css(fonts)))\">\(s)</span>"); s = "" } }
        func seen(_ w: inout Inline) { w.sizes.append((l.size ?? 10, l.font)) }
        if let text { s = text.escaped; seen(&w); flush(&w); return }
        for k in flat(r.kids) {
            if k.name == "fldChar" {
                switch k.attrs["fldCharType"] {
                case "begin":
                    w.fields.append(("", false, false))
                    if let c = k["ffData"]?["checkBox"] { s += c.on("checked") ?? c.on("default") ?? false ? "☒" : "☐"; seen(&w) }
                case "separate": if !w.fields.isEmpty {
                    w.fields[w.fields.count - 1].result = true
                    if let v = page(w.fields.last!.code, w.place) { s += v.escaped; seen(&w); w.fields[w.fields.count - 1].replaced = true }
                }
                case "end":
                    if let f = w.fields.popLast(), !f.result, let v = page(f.code, w.place) { s += v.escaped; seen(&w) }
                default: break
                }
                continue
            }
            if k.name == "instrText" { if !w.fields.isEmpty { w.fields[w.fields.count - 1].code += k.text }; continue }
            if w.fields.contains(where: { !$0.result || $0.replaced }) || l.hidden == true { continue }
            switch k.name {
            case "t": if !k.text.isEmpty { s += k.text.escaped; seen(&w) }
            case "tab", "ptab": flush(&w); w.add(Inline.tab); w.hasTab = true; seen(&w)
            case "br", "cr":
                let t = k.attrs["type"]
                if t == "page" || t == "column" { flush(&w); w.pieces.append(""); if t == "column" { w.columns.insert(w.pieces.count - 1) } } else { s += "<br>"; seen(&w) }
            case "noBreakHyphen": s += "&#8209;"; seen(&w)
            case "softHyphen": s += "&shy;"
            case "sym":
                if let c = k.attrs["char"].flatMap({ UInt32($0, radix: 16) }).flatMap(UnicodeScalar.init) { s += Self.symbols(String(Character(c)), k.attrs["font"]).escaped; seen(&w) }
            case "footnoteReference", "endnoteReference":
                let foot = k.name == "footnoteReference"
                guard w.place.part == main, let id = k.attrs["id"], let n = (foot ? footnotes : endnotes)[id] else { break }
                noteCount += 1
                let mine = noteCount
                flush(&w)
                var sup = l; sup.vert = "superscript"
                w.add("<span class=\"fn \(cls(sup.css(fonts)))\" data-n=\"\(mine)\">\(mine)</span>"); seen(&w)
                var pl = w.place; pl.table = TableLook(); pl.firstPage = false; pl.width = w.place.geometry.width - w.place.geometry.left - w.place.geometry.right
                noteNumber = mine
                notes[mine] = blocks(flat(n.kids), pl)
                noteNumber = nil
            case "footnoteRef", "endnoteRef": if let n = noteNumber { s += "\(n)"; seen(&w) }
            case "drawing", "pict", "object": flush(&w); drawing(k, &w)
            default: break
            }
        }
        flush(&w)
    }
    private var noteNumber: Int?

    // MARK: pictures and shapes

    private func drawing(_ n: Node, _ w: inout Inline) {
        let pt = 1 / 12700.0
        guard let box = n["inline"] ?? n["anchor"] else { old(n, &w); return }
        let cx = min(3000, max(0, (box["extent"]?.num("cx") ?? 0) * pt)), cy = min(3000, max(0, (box["extent"]?.num("cy") ?? 0) * pt))
        guard let data = box["graphic"]?["graphicData"], let c = data.kids.first, cx > 0 || cy > 0 else { return }
        let inner = shape(c, cx, cy, w.place)
        guard !inner.isEmpty else { return }
        let size = "width:\(u(cx));height:\(u(cy));"
        guard box.name == "anchor" else {
            // A picture wider than the column is made to fit, like Word does when it is put in.
            w.add("<span class=\"im\" style=\"\(size)\">\(inner)</span>")
            return
        }
        let g = w.place.geometry, h = box["positionH"], v = box["positionV"]
        let hFrom = h?.attrs["relativeFrom"] ?? "column", vFrom = v?.attrs["relativeFrom"] ?? "paragraph"
        let hAlign = h?["align"]?.text, vAlign = v?["align"]?.text
        let dx = (h?["posOffset"].flatMap { Double($0.text) } ?? 0) * pt, dy = (v?["posOffset"].flatMap { Double($0.text) } ?? 0) * pt
        guard dx.isFinite, dy.isFinite else { return }
        let span: (Double, Double) = hFrom == "page" ? (0, g.width) : hFrom == "leftMargin" ? (0, g.left) : hFrom == "rightMargin" ? (g.width - g.right, g.width) : (g.left, g.width - g.right)
        func x() -> Double { switch hAlign { case "right", "outside": return span.1 - cx; case "center": return (span.0 + span.1 - cx) / 2; case "left", "inside": return span.0; default: return span.0 + dx } }
        let onPaper = ["page", "margin", "topMargin", "bottomMargin"].contains(vFrom) && w.place.firstPage
        let wrap = box.kids.first { $0.name.hasPrefix("wrap") }?.name ?? "wrapNone"
        let gapX = max((box.num("distL") ?? 0), (box.num("distR") ?? 0)) * pt, gapY = (box.num("distB") ?? 0) * pt
        let middle = x() + cx / 2 - g.left, side = middle > (g.width - g.left - g.right) / 2 ? "right" : "left"
        if wrap == "wrapNone" || (onPaper && w.place.page != nil) {
            if onPaper {
                let r: (Double, Double) = vFrom == "page" ? (0, g.height) : vFrom == "topMargin" ? (0, g.top) : vFrom == "bottomMargin" ? (g.height - g.bottom, g.height) : (g.top, g.height - g.bottom)
                let y = vAlign == "bottom" || vAlign == "outside" ? r.1 - cy : vAlign == "center" ? (r.0 + r.1 - cy) / 2 : vAlign != nil ? r.0 : r.0 + dy
                paper += "<div style=\"position:absolute;left:\(u(x()));top:\(u(y));\(size)\">\(inner)</div>"
            } else {
                w.add("<span class=\"im\" style=\"position:absolute;left:\(u(x() - g.left));top:\(u(vFrom == "paragraph" || vFrom == "line" ? dy : 0));\(size)\(box.attrs["behindDoc"] == "1" ? "z-index:-1;" : "")\">\(inner)</span>"); w.floats = true
            }
        } else if wrap == "wrapTopAndBottom" {
            w.add("<span class=\"im\" style=\"display:block;\(size)margin:\(u(max(0, vFrom == "paragraph" ? dy : 0))) 0 \(u(gapY)) \(u(max(0, x() - g.left)))\">\(inner)</span>")
        } else {
            let in_ = side == "left" ? max(0, x() - g.left) : max(0, g.width - g.right - x() - cx)
            let html = "<span class=\"im\" style=\"float:\(side);\(size)margin-top:\(u(max(0, vFrom == "paragraph" ? dy : 0)));margin-bottom:\(u(gapY));margin-\(side):\(u(in_));margin-\(side == "left" ? "right" : "left"):\(u(gapX))\">\(inner)</span>"
            // A float has to come before the text it stands beside.
            w.pieces[w.pieces.count - 1] = html + w.pieces.last!
        }
    }

    private func color(_ n: Node?) -> String? {
        guard let n else { return nil }
        if let c = n["srgbClr"]?.val { return RunLook.hex(c) }
        if let s = n["schemeClr"], let hex = theme[s.val ?? ""], hex.count == 6, let v = UInt32(hex, radix: 16) {
            var rgb = [16, 8, 0].map { Double(v >> $0 & 255) / 255 }
            if let m = s["lumMod"]?.num("val") { rgb = rgb.map { $0 * m / 100_000 } }
            if let o = s["lumOff"]?.num("val") { rgb = rgb.map { min(1, $0 + o / 100_000) } }
            return "#" + rgb.map { String(format: "%02x", Int(max(0, min(1, $0)) * 255)) }.joined()
        }
        if let c = n["sysClr"]?.attrs["lastClr"] { return RunLook.hex(c) }
        return nil
    }

    private func shape(_ c: Node, _ cx: Double, _ cy: Double, _ place: Place, depth: Int = 0) -> String {
        guard depth < 8 else { return "" }
        let pt = 1 / 12700.0
        switch c.name {
        case "pic":
            let turn = (c["spPr"]?["xfrm"]?.num("rot") ?? 0) / 60000
            guard let src = image(c["blipFill"]?["blip"]?.attrs["embed"], place.part) else { return Self.missing("Picture", cx, cy) }
            let k = c["blipFill"]?["srcRect"], l = (k?.num("l") ?? 0) / 1e5, t = (k?.num("t") ?? 0) / 1e5, r = (k?.num("r") ?? 0) / 1e5, b = (k?.num("b") ?? 0) / 1e5
            let wide = 1 - l - r, high = 1 - t - b
            let line = (c["spPr"]?["ln"]).flatMap { n in color(n["solidFill"]).map { "outline:\(u((n.num("w") ?? 9525) * pt)) solid \($0);" } } ?? ""
            let round = c["spPr"]?["prstGeom"]?.attrs["prst"].map { $0 == "ellipse" ? "border-radius:50%;" : $0 == "roundRect" ? "border-radius:\(u(min(cx, cy) * 0.16));" : "" } ?? ""
            guard wide > 0.01, high > 0.01 else { return "" }
            return "<span class=\"cut\" style=\"\(line)\(round)\(turn == 0 ? "" : "transform:rotate(\(turn)deg);")\"><img src=\"\(src)\" style=\"width:\(100 / wide)%;height:\(100 / high)%;left:\(-l / wide * 100)%;top:\(-t / high * 100)%\"></span>"
        case "wsp":
            let sp = c["spPr"], geo = sp?["prstGeom"]?.attrs["prst"] ?? "rect"
            let fill = sp?["noFill"] != nil ? nil : color(sp?["solidFill"]) ?? color(c["style"]?["fillRef"].flatMap { $0.attrs["idx"] == "0" ? nil : $0 })
            let ln = sp?["ln"], stroke = ln?["noFill"] != nil ? nil : color(ln?["solidFill"]) ?? color(c["style"]?["lnRef"].flatMap { $0.attrs["idx"] == "0" ? nil : $0 })
            let wide = (ln?.num("w") ?? 9525) * pt
            var css = "", text = ""
            if let t = c["txbx"]?["txbxContent"] {
                let b = c["bodyPr"], inL = (b?.num("lIns") ?? 91440) * pt, inR = (b?.num("rIns") ?? 91440) * pt, inT = (b?.num("tIns") ?? 45720) * pt, inB = (b?.num("bIns") ?? 45720) * pt
                let dx = geo == "ellipse" ? cx * 0.146 : 0, dy = geo == "ellipse" ? cy * 0.146 : 0
                var p = place; p.width = max(10, cx - inL - inR - dx * 2); p.firstPage = false; p.table = TableLook()
                css = "padding:\(u(inT + dy)) \(u(inR + dx)) \(u(inB + dy)) \(u(inL + dx));display:flex;flex-direction:column;justify-content:\(["ctr": "center", "b": "flex-end"][b?.attrs["anchor"] ?? ""] ?? "flex-start");"
                text = "<div>\(blocks(flat(t.kids), p))</div>"
            }
            if geo.lowercased().contains("line") || geo.contains("Connector") {
                guard let stroke else { return "" }
                let flip = sp?["xfrm"]?.attrs["flipV"] == "1"
                return "<svg width=\"100%\" height=\"100%\" style=\"overflow:visible\"><line x1=\"0\" y1=\"\(flip ? "100%" : "0")\" x2=\"100%\" y2=\"\(flip ? "0" : "100%")\" stroke=\"\(stroke)\" stroke-width=\"\(wide * 1.25)\"/></svg>"
            }
            if fill == nil, stroke == nil, text.isEmpty { return "" }
            if let fill { css += "background:\(fill);" }
            if let stroke { css += "border:\(u(wide)) solid \(stroke);" }
            if geo == "ellipse" { css += "border-radius:50%;" } else if geo == "roundRect" { css += "border-radius:\(u(min(cx, cy) * 0.1667));" }
            let turn = (sp?["xfrm"]?.num("rot") ?? 0) / 60000
            return "<span class=\"bx\" style=\"\(css)\(turn == 0 ? "" : "transform:rotate(\(turn)deg);")\">\(text)</span>"
        case "wgp", "grpSp":
            let x = c["grpSpPr"]?["xfrm"], ox = x?["chOff"]?.num("x") ?? 0, oy = x?["chOff"]?.num("y") ?? 0
            let kx = cx / max(1, x?["chExt"]?.num("cx") ?? cx / pt), ky = cy / max(1, x?["chExt"]?.num("cy") ?? cy / pt)
            return c.kids.map { k in
                let f = k["spPr"]?["xfrm"] ?? k["grpSpPr"]?["xfrm"]
                guard let f, let o = f["off"], let e = f["ext"] else { return "" }
                let w = (e.num("cx") ?? 0) * kx, h = (e.num("cy") ?? 0) * ky
                let s = shape(k, w, h, place, depth: depth + 1)
                return s.isEmpty ? "" : "<span style=\"position:absolute;left:\(u(((o.num("x") ?? 0) - ox) * kx));top:\(u(((o.num("y") ?? 0) - oy) * ky));width:\(u(w));height:\(u(h))\">\(s)</span>"
            }.joined()
        case "chart": return Self.missing("Chart", cx, cy)
        case "relIds": return Self.missing("Diagram", cx, cy)
        default: return ""
        }
    }

    /// What can't be drawn leaves a frame, so nobody thinks it was never there.
    private static func missing(_ what: String, _ cx: Double, _ cy: Double) -> String {
        guard cx > 30, cy > 14 else { return "" }
        return "<span class=\"bx\" style=\"border:1px solid #bbb;background:#f6f6f6;display:flex;align-items:center;justify-content:center;font:\(u(9)) 'Helvetica Neue';color:#777\">\(what)</span>"
    }

    /// Pictures from before 2007: VML.
    private func old(_ n: Node, _ w: inout Inline) {
        func measure(_ s: String, _ key: String) -> Double? {
            for part in s.split(separator: ";") {
                let kv = part.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
                guard kv.count == 2, kv[0] == key, let v = Double(kv[1].prefix { $0.isNumber || $0 == "." }) else { continue }
                return min(3000, v * (kv[1].hasSuffix("in") ? 72 : kv[1].hasSuffix("cm") ? 28.35 : kv[1].hasSuffix("mm") ? 2.835 : kv[1].hasSuffix("px") ? 0.75 : 1))
            }
            return nil
        }
        for s in n.kids where s.attrs["style"] != nil {
            let st = s.attrs["style"]!
            guard let cx = measure(st, "width"), let cy = measure(st, "height"), cx > 0, cy > 0 else { continue }
            if let i = s.find("imagedata"), let src = image(i.attrs["id"], w.place.part) {
                w.add("<span class=\"im\" style=\"width:\(u(cx));height:\(u(cy))\"><img src=\"\(src)\" style=\"width:100%;height:100%\"></span>")
            } else if let t = s.find("txbxContent") {
                var p = w.place; p.width = cx; p.firstPage = false; p.table = TableLook()
                w.add("<span class=\"im\" style=\"width:\(u(cx));min-height:\(u(cy))\">\(blocks(flat(t.kids), p))</span>")
            }
        }
    }

    private func image(_ id: String?, _ part: String) -> String? {
        guard let r = relation(id, part), !r.outside, let d = zip.read(Self.resolve(part, r.target)), d.count > 8 else { return nil }
        let head = [UInt8](d.prefix(64)), kind: String
        switch Sniffer.format(head: head) {
        case .jpg: kind = "jpeg"
        case .png: kind = "png"
        case .gif: kind = "gif"
        case .webp: kind = "webp"
        case .bmp: kind = "bmp"
        default:
            if head.starts(with: [0x49, 0x49, 0x2A]) || head.starts(with: [0x4D, 0x4D, 0]) { kind = "tiff" } else { return nil }       // EMF and WMF: macOS can't draw them
        }
        return "data:image/\(kind);base64,\(d.base64EncodedString())"
    }

    // MARK: tables

    private func table(_ t: Node, _ gap: Double, _ place: Place) -> String {
        let pr = t["tblPr"], ch = chain(pr?["tblStyle"]?.val ?? styles.first { $0.value.node.attrs["type"] == "table" && $0.value.node.attrs["default"] == "1" }?.key)
        let rows = flat(t.kids).filter { $0.name == "tr" }
        guard !rows.isEmpty else { return "" }
        // Which parts of the style are switched on.
        let look = pr?["tblLook"], bits = look?.val.flatMap { Int($0, radix: 16) } ?? 0x04A0
        func flag(_ n: String, _ bit: Int) -> Bool { look?.attrs[n].map { $0 == "1" || $0 == "true" } ?? (bits & bit != 0) }
        let on = (first: flag("firstRow", 0x20), last: flag("lastRow", 0x40), left: flag("firstColumn", 0x80), right: flag("lastColumn", 0x100), bandH: !flag("noHBand", 0x200), bandV: !flag("noVBand", 0x400))
        func margin(_ side: String, _ other: String) -> Double? {
            for m in [pr?["tblCellMar"]] + ch.map({ $0.node["tblPr"]?["tblCellMar"] }) { if let v = (m?[side] ?? m?[other])?.num("w") { return v / 20 } }
            return nil
        }
        let mar = (top: margin("top", "top") ?? 0, left: margin("left", "start") ?? 5.4, bottom: margin("bottom", "bottom") ?? 0, right: margin("right", "end") ?? 5.4)

        // Column widths: what the cells say, then the grid.
        var grid = t["tblGrid"]?.all("gridCol").map { ($0.num("w") ?? 0) / 20 } ?? []
        struct Cell { let node: Node, col: Int, span: Int, merge: String?, pr: Node? }
        var all: [[Cell]] = []
        for r in rows {
            var col = Int(r["trPr"]?["gridBefore"]?.num("val") ?? 0), line: [Cell] = []
            for c in flat(r.kids) where c.name == "tc" {
                let p = c["tcPr"], span = max(1, min(64, Int(p?["gridSpan"]?.num("val") ?? 1)))
                line.append(Cell(node: c, col: max(0, min(200, col)), span: span, merge: p?["vMerge"].map { $0.val ?? "continue" }, pr: p))
                col += span
            }
            all.append(line)
        }
        let columns = max(1, all.map { ($0.last?.col ?? 0) + ($0.last?.span ?? 1) }.max() ?? 1)
        while grid.count < columns { grid.append(0) }
        var said = [Double?](repeating: nil, count: grid.count)
        for c in all.joined() where c.span == 1 && said[c.col] == nil { if let w = c.pr?["tcW"], w.attrs["type"] ?? "dxa" == "dxa", let v = w.num("w"), v > 0 { said[c.col] = v / 20 } }
        for i in grid.indices { if let s = said[i] { grid[i] = s } }
        var total = grid.reduce(0, +)
        if total <= 0 || grid.prefix(columns).contains(0) { let rest = max(place.width - total, 20) / Double(max(1, grid.filter { $0 <= 0 }.count)); grid = grid.map { $0 > 0 ? $0 : rest }; total = grid.reduce(0, +) }
        if let w = pr?["tblW"], let v = w.num("w"), v > 0 {
            let want = w.attrs["type"] == "pct" ? place.width * v / 5000 : w.attrs["type"] == "dxa" && said.allSatisfy({ $0 == nil }) ? v / 20 : total
            grid = grid.map { $0 * want / total }; total = want
        }

        var css = "width:\(u(total));"
        let jc = pr?["jc"]?.val, over = (place.width - total) / 2
        let left = jc == "center" ? over : jc == "right" || jc == "end" ? over * 2 : (pr?["tblInd"]?.num("w") ?? 0) / 20 - (modern ? 0 : mar.left)
        css += "margin:\(u(gap)) 0 0 \(u(left));"
        func lines(_ n: Node?, _ side: String) -> Node? { n?[side] ?? (side == "left" ? n?["start"] : side == "right" ? n?["end"] : nil) }
        func cond(_ s: Style, _ name: String) -> Node? { s.node.all("tblStylePr").first { $0.attrs["type"] == name } }
        let band = max(1, Int(ch.lazy.compactMap { $0.node["tblPr"]?["tblStyleRowBandSize"]?.num("val") }.first ?? 1))

        var out = "<table class=\"\(cls(css))\"><colgroup>" + grid.prefix(columns).map { "<col style=\"width:\(u($0))\">" }.joined() + "</colgroup>"
        var head = true, opened = false
        for (i, r) in rows.enumerated() {
            let isHead = head && r["trPr"]?.on("tblHeader") == true
            if i == 0, isHead { out += "<thead>" }
            if !isHead, !opened { out += (i > 0 ? "</thead>" : "") + "<tbody>"; opened = true }
            head = isHead
            var height = ""
            if let h = r["trPr"]?["trHeight"], let v = h.num("val") { height = " style=\"height:\(u(min(2000, v / 20)))\"" }
            let long = all[i].contains { c in var n = 0; Self.count(c.node, &n); return n > 900 }
            out += "<tr\(r["trPr"]?.on("cantSplit") == true || !long ? " class=\"ns\"" : "")\(height)>"
            if let f = all[i].first, f.col > 0 { out += "<td colspan=\"\(f.col)\"></td>" }
            for c in all[i] {
                if let m = c.merge, m != "restart" { continue }
                var down = 1
                if c.merge == "restart" { while i + down < all.count, let n = all[i + down].first(where: { $0.col == c.col }), n.merge != nil, n.merge != "restart" { down += 1 } }
                // Nearest rule first: corners, first and last row, first and last column, bands, the whole table.
                var names: [String] = []
                let lastRow = i + down == rows.count, lastCol = c.col + c.span >= columns
                if on.first, i == 0 { if on.left, c.col == 0 { names.append("nwCell") }; if on.right, lastCol { names.append("neCell") }; names.append("firstRow") }
                else if on.last, lastRow { names.append("lastRow") }
                if on.left, c.col == 0 { names.append("firstCol") } else if on.right, lastCol { names.append("lastCol") }
                if on.bandH, !(on.first && i == 0), !(on.last && lastRow) { names.append((i - (on.first ? 1 : 0)) / band % 2 == 0 ? "band1Horz" : "band2Horz") }
                if on.bandV { names.append((c.col - (on.left ? 1 : 0)) % 2 == 0 ? "band1Vert" : "band2Vert") }
                let rules = names.flatMap { n in ch.compactMap { cond($0, n) } }
                var inner = place
                inner.table.run = (rules.map { RunLook($0["rPr"], theme) } + ch.map(\.run)).reduce(RunLook()) { $0.over($1) }
                inner.table.para = (rules.map { ParaLook($0["pPr"]) } + ch.map(\.para)).reduce(ParaLook()) { $0.over($1) }
                let m = c.pr?["tcMar"]
                func pad(_ a: String, _ b: String, _ d: Double) -> Double { ((m?[a] ?? m?[b])?.num("w")).map { $0 / 20 } ?? d }
                let pL = pad("left", "start", mar.left), pR = pad("right", "end", mar.right), pT = pad("top", "top", mar.top), pB = pad("bottom", "bottom", mar.bottom)
                let wide = grid[c.col..<min(grid.count, c.col + c.span)].reduce(0, +)
                inner.width = max(10, wide - pL - pR); inner.firstPage = false
                var s = ""
                for (side, outer, inside) in [("top", i == 0, "insideH"), ("bottom", lastRow, "insideH"), ("left", c.col == 0, "insideV"), ("right", lastCol, "insideV")] {
                    let key = outer ? side : inside
                    var found = lines(c.pr?["tcBorders"], side)
                    for q in rules where found == nil {
                        let b = q["tcPr"]?["tcBorders"]
                        // Inside a first row «insideH» can't happen, its own bottom line does.
                        found = lines(b, side) ?? (outer ? nil : lines(b, inside))
                    }
                    if let b = found ?? lines(pr?["tblBorders"], key) ?? ch.lazy.compactMap({ lines($0.node["tblPr"]?["tblBorders"], key) }).first, let l = Self.border(b) { s += "border-\(side):\(l);" }
                }
                let shade = ([c.pr] + rules.map { $0["tcPr"] } + ch.map { $0.node["tcPr"] }).lazy.compactMap { $0?["shd"] }.first.flatMap(RunLook.fill)
                if let shade { s += "background:\(shade);" }
                s += "padding:\(u(pT)) \(u(pR)) \(u(pB)) \(u(pL));"
                if let v = c.pr?["vAlign"]?.val { s += "vertical-align:\(v == "center" ? "middle" : v == "bottom" ? "bottom" : "top");" }
                if c.pr?["textDirection"]?.val == "btLr" { s += "writing-mode:vertical-rl;" }
                var tail = 0.0
                let text = blocks(flat(c.node.kids), inner, tail: &tail)
                out += "<td class=\"\(cls(s))\"\(c.span > 1 ? " colspan=\"\(c.span)\"" : "")\(down > 1 ? " rowspan=\"\(down)\"" : "")>\(text)\(tail > 0 ? "<div style=\"height:\(u(tail))\"></div>" : "")</td>"
            }
            out += "</tr>"
        }
        return out + (opened ? "</tbody>" : "</thead>") + "</table>"
    }

    private static func count(_ n: Node, _ c: inout Int) { c += n.text.count; for k in n.kids where c < 1000 { count(k, &c) } }
}

/// Word's formulas as MathML, which WebKit draws.
enum MathText {
    static func html(_ n: Node, _ block: Bool) -> String {
        let all = n.name == "oMathPara" ? n.all("oMath") : [n]
        return all.map { "<math\(block ? " display=\"block\"" : "")>\(row($0.kids))</math>" }.joined()
    }
    private static func row(_ k: [Node]) -> String { "<mrow>" + k.map(one).joined() + "</mrow>" }
    private static func part(_ n: Node, _ c: String) -> String { row(n[c]?.kids ?? []) }

    private static func one(_ n: Node) -> String {
        switch n.name {
        case "r":
            let plain = n["rPr"]?["sty"]?.val == "p"
            return n.all("t").map { text($0.text, plain) }.joined()
        case "f":
            let line = n["fPr"]?["type"]?.val == "noBar" ? " linethickness=\"0\"" : ""
            return "<mfrac\(line)>\(part(n, "num"))\(part(n, "den"))</mfrac>"
        case "sSup": return "<msup>\(part(n, "e"))\(part(n, "sup"))</msup>"
        case "sSub": return "<msub>\(part(n, "e"))\(part(n, "sub"))</msub>"
        case "sSubSup": return "<msubsup>\(part(n, "e"))\(part(n, "sub"))\(part(n, "sup"))</msubsup>"
        case "rad":
            if n["radPr"]?.on("degHide") == true || (n["deg"]?.kids ?? []).isEmpty { return "<msqrt>\(part(n, "e"))</msqrt>" }
            return "<mroot>\(part(n, "e"))\(part(n, "deg"))</mroot>"
        case "d":
            let p = n["dPr"], sep = p?["sepChr"]?.val ?? "|"
            return "<mrow><mo stretchy=\"true\">\((p?["begChr"]?.val ?? "(").escaped)</mo>" + n.all("e").map { row($0.kids) }.joined(separator: "<mo>\(sep.escaped)</mo>") + "<mo stretchy=\"true\">\((p?["endChr"]?.val ?? ")").escaped)</mo></mrow>"
        case "nary":
            let p = n["naryPr"], c = "<mo largeop=\"true\">\((p?["chr"]?.val ?? "∫").escaped)</mo>", t = p?["limLoc"]?.val == "undOvr" ? "munderover" : "msubsup"
            return "<mrow><\(t)>\(c)\(part(n, "sub"))\(part(n, "sup"))</\(t)>\(part(n, "e"))</mrow>"
        case "func": return "<mrow>\(part(n, "fName"))<mo>&#8289;</mo>\(part(n, "e"))</mrow>"
        case "limLow": return "<munder>\(part(n, "e"))\(part(n, "lim"))</munder>"
        case "limUpp": return "<mover>\(part(n, "e"))\(part(n, "lim"))</mover>"
        case "acc": return "<mover accent=\"true\">\(part(n, "e"))<mo>\((n["accPr"]?["chr"]?.val ?? "\u{0302}").escaped)</mo></mover>"
        case "bar": return "<mover>\(part(n, "e"))<mo>¯</mo></mover>"
        case "m": return "<mtable>" + n.all("mr").map { "<mtr>" + $0.all("e").map { "<mtd>\(row($0.kids))</mtd>" }.joined() + "</mtr>" }.joined() + "</mtable>"
        case "eqArr": return "<mtable>" + n.all("e").map { "<mtr><mtd>\(row($0.kids))</mtd></mtr>" }.joined() + "</mtable>"
        case "box", "borderBox", "groupChr", "phant", "sPre": return part(n, "e")
        default: return ""
        }
    }

    private static func text(_ s: String, _ plain: Bool) -> String {
        var out = "", digits = "", word = ""
        func end() {
            if !digits.isEmpty { out += "<mn>\(digits)</mn>"; digits = "" }
            if !word.isEmpty { out += "<mi mathvariant=\"normal\">\(word.escaped)</mi>"; word = "" }
        }
        for c in s {
            if c.isNumber || (c == "." || c == ",") && !digits.isEmpty { if !word.isEmpty { end() }; digits.append(c) }
            else if c.isLetter { if plain { if !digits.isEmpty { end() }; word.append(c) } else { end(); out += "<mi>\(String(c).escaped)</mi>" } }
            else if c.isWhitespace { end(); out += "<mspace width=\"0.25em\"/>" }
            else { end(); out += "<mo>\(String(c).escaped)</mo>" }
        }
        end()
        return out
    }
}
