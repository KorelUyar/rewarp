import CoreText
import Foundation

/// How a run of text looks. nil = not said here, ask the next one.
struct RunLook {
    var font: String?, size: Double?, bold: Bool?, italic: Bool?, underline: String?, strike: Bool?, caps: Bool?, smallCaps: Bool?
    var color: String?, highlight: String?, shade: String?, vert: String?, spacing: Double?, hidden: Bool?, rtl: Bool?, raise: Double?

    init() {}
    init(_ n: Node?, _ theme: [String: String]) {
        guard let n else { return }
        if let f = n["rFonts"] {
            font = f.attrs["asciiTheme"].flatMap { theme[$0.hasPrefix("major") ? "major" : "minor"] } ?? f.attrs["ascii"] ?? f.attrs["hAnsi"] ?? f.attrs["cs"]
        }
        size = n["sz"]?.num("val").map { $0 / 2 }
        bold = n.on("b"); italic = n.on("i"); strike = n.on("strike") ?? n.on("dstrike"); caps = n.on("caps"); smallCaps = n.on("smallCaps")
        hidden = n.on("vanish"); rtl = n.on("rtl"); underline = n["u"]?.val
        color = n["color"].map { $0.attrs["themeColor"].flatMap { theme[$0] } ?? $0.val ?? "auto" }
        if let c = n["color"], let v = c.val, v != "auto" { color = v }          // Word writes the final colour too, tints included
        highlight = n["highlight"]?.val
        shade = n["shd"].flatMap(Self.fill)
        vert = n["vertAlign"]?.val
        spacing = n["spacing"]?.num("val").map { $0 / 20 }
        raise = n["position"]?.num("val").map { $0 / 2 }
    }

    func over(_ b: RunLook) -> RunLook {
        var r = self
        r.font = font ?? b.font; r.size = size ?? b.size; r.bold = bold ?? b.bold; r.italic = italic ?? b.italic; r.underline = underline ?? b.underline
        r.strike = strike ?? b.strike; r.caps = caps ?? b.caps; r.smallCaps = smallCaps ?? b.smallCaps; r.color = color ?? b.color
        r.highlight = highlight ?? b.highlight; r.shade = shade ?? b.shade; r.vert = vert ?? b.vert; r.spacing = spacing ?? b.spacing
        r.hidden = hidden ?? b.hidden; r.rtl = rtl ?? b.rtl; r.raise = raise ?? b.raise
        return r
    }

    static func fill(_ n: Node) -> String? { n.attrs["fill"].flatMap { hex($0) } ?? (n.val == "solid" ? n.attrs["color"].flatMap { hex($0) } : nil) }
    /// Only six hex digits ever reach the page.
    static func hex(_ s: String) -> String? { s.count == 6 && s.allSatisfy(\.isHexDigit) ? "#" + s : nil }

    func css(_ fonts: Fonts) -> String {
        var c = ""
        let small = vert == "superscript" || vert == "subscript"
        if let f = font { c += "font-family:\(fonts.css(f));" }
        if let s = size { c += "font-size:\(u(small ? s * 0.65 : s));" } else if small { c += "font-size:65%;" }
        if let b = bold { c += "font-weight:\(b ? 700 : 400);" }
        if let i = italic { c += "font-style:\(i ? "italic" : "normal");" }
        var lines: [String] = []
        if let un = underline, un != "none" { lines.append("underline") }
        if strike == true { lines.append("line-through") }
        if !lines.isEmpty { c += "text-decoration:\(lines.joined(separator: " "))\(["double": " double", "dotted": " dotted", "dash": " dashed", "wave": " wavy"][underline ?? ""] ?? "");" }
        if caps == true { c += "text-transform:uppercase;" } else if smallCaps == true { c += "font-variant:small-caps;" }
        if let k = color { c += "color:\(Self.hex(k) ?? "#000");" }
        if let h = highlight.flatMap({ Self.marks[$0] }) ?? shade { c += "background:\(h);" }
        if vert == "superscript" { c += "vertical-align:super;line-height:0;" } else if vert == "subscript" { c += "vertical-align:sub;line-height:0;" }
        else if let r = raise, r != 0 { c += "position:relative;top:\(u(-r));" }
        if let s = spacing, s != 0 { c += "letter-spacing:\(u(s));" }
        return c
    }

    private static let marks = ["yellow": "#ff0", "green": "#0f0", "cyan": "#0ff", "magenta": "#f0f", "blue": "#00f", "red": "#f00", "darkBlue": "#000080", "darkCyan": "#008080",
                                "darkGreen": "#008000", "darkMagenta": "#800080", "darkRed": "#800000", "darkYellow": "#808000", "darkGray": "#808080", "lightGray": "#c0c0c0", "black": "#000"]
}

struct ParaLook {
    struct Tab: Equatable { var pos: Double, kind: String, leader: String }
    var style: String?, align: String?, left: Double?, right: Double?, first: Double?, before: Double?, after: Double?, line: Double?, rule: String?
    var keepNext: Bool?, keepLines: Bool?, breakBefore: Bool?, contextual: Bool?, bidi: Bool?, widow: Bool?
    /// «Automatic» spacing, from web pages: the larger of two counts, and there is none inside a list.
    var autoBefore: Bool?, autoAfter: Bool?
    var num: String?, level: Int?, tabs: [Tab]?, borders: [String: Node] = [:], shade: String?

    init() {}
    init(_ n: Node?) {
        guard let n else { return }
        style = n["pStyle"]?.val; align = n["jc"]?.val
        if let i = n["ind"] {
            left = (i.num("left") ?? i.num("start")).map { $0 / 20 }; right = (i.num("right") ?? i.num("end")).map { $0 / 20 }
            first = i.num("hanging").map { -$0 / 20 } ?? i.num("firstLine").map { $0 / 20 }
        }
        if let s = n["spacing"] {
            autoBefore = s.attrs["beforeAutospacing"].map { $0 == "1" || $0 == "true" }; autoAfter = s.attrs["afterAutospacing"].map { $0 == "1" || $0 == "true" }
            before = s.attrs["beforeAutospacing"] == "1" ? 14 : s.num("before").map { $0 / 20 }
            after = s.attrs["afterAutospacing"] == "1" ? 14 : s.num("after").map { $0 / 20 }
            line = s.num("line"); rule = s.num("line") == nil ? nil : s.attrs["lineRule"] ?? "auto"
        }
        keepNext = n.on("keepNext"); keepLines = n.on("keepLines"); breakBefore = n.on("pageBreakBefore"); contextual = n.on("contextualSpacing"); bidi = n.on("bidi"); widow = n.on("widowControl")
        num = n["numPr"]?["numId"]?.val; level = n["numPr"]?["ilvl"]?.num("val").map { max(0, min(8, Int($0))) }
        tabs = n["tabs"]?.all("tab").compactMap { t in t.num("pos").map { Tab(pos: $0 / 20, kind: t.val ?? "left", leader: t.attrs["leader"] ?? "none") } }
        for b in n["pBdr"]?.kids ?? [] { borders[b.name] = b }
        shade = n["shd"].flatMap(RunLook.fill)
    }

    func over(_ b: ParaLook) -> ParaLook {
        var r = self
        r.style = style ?? b.style; r.align = align ?? b.align; r.left = left ?? b.left; r.right = right ?? b.right; r.first = first ?? b.first
        r.before = before ?? b.before; r.after = after ?? b.after; r.line = line ?? b.line; r.rule = rule ?? b.rule
        r.autoBefore = autoBefore ?? b.autoBefore; r.autoAfter = autoAfter ?? b.autoAfter
        r.keepNext = keepNext ?? b.keepNext; r.keepLines = keepLines ?? b.keepLines; r.breakBefore = breakBefore ?? b.breakBefore; r.contextual = contextual ?? b.contextual
        r.bidi = bidi ?? b.bidi; r.widow = widow ?? b.widow; r.num = num ?? b.num; r.level = level ?? b.level; r.shade = shade ?? b.shade
        if let mine = tabs, let theirs = b.tabs {                // tabs add up; «clear» takes one away
            r.tabs = mine + theirs.filter { t in !mine.contains { abs($0.pos - t.pos) < 0.1 } }
        } else { r.tabs = tabs ?? b.tabs }
        r.borders = b.borders.merging(borders) { _, x in x }
        return r
    }
}

/// WebKit prints 1.25 px on one point.
func u(_ pt: Double) -> String { String(format: "%.3fpx", pt * 1.25) }

extension String {
    var escaped: String {
        var s = ""; s.reserveCapacity(utf8.count)
        for c in unicodeScalars {
            switch c {
            case "&": s += "&amp;"
            case "<": s += "&lt;"
            case ">": s += "&gt;"
            case "\"": s += "&quot;"
            case "'": s += "&#39;"
            default: s.unicodeScalars.append(c)
            }
        }
        return s
    }
}

/// Font names from the file, and what stands in on a Mac without Office. Carlito and Caladea have exactly the widths of
/// Calibri and Cambria, so lines and pages break where they do in Word.
final class Fonts {
    /// Where the bundled fonts are; nil = not bundled (then Helvetica and Times help out).
    static let folder: URL? = {
        let u = ProcessInfo.processInfo.environment["REWARP_FONTS"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Bundle.main.resourceURL?.appendingPathComponent("Fonts", isDirectory: true)
        return u.flatMap { Files.exists($0.appendingPathComponent("Carlito-Regular.ttf")) ? $0 : nil }
    }()
    private static let twins = ["calibri": "Carlito", "cambria": "Caladea"]
    private static let similar: [String: (String, Double)] = ["aptos": ("Helvetica Neue", 1.2), "segoe ui": ("Helvetica Neue", 1.33), "calibri light": ("Carlito", 1.2207), "aptos display": ("Helvetica Neue", 1.2), "consolas": ("Menlo", 1.17),
        "candara": ("Optima", 1.22), "corbel": ("Helvetica Neue", 1.22), "constantia": ("Georgia", 1.22), "garamond": ("Garamond", 1.12), "century gothic": ("Futura", 1.2), "book antiqua": ("Palatino", 1.25),
        "liberation sans": ("Arial", 1.15), "liberation serif": ("Times New Roman", 1.15), "cambria math": ("STIX Two Math", 1.17)]
    private var known: [String: (css: String, line: Double)] = [:]
    private(set) var needed: Set<String> = []

    func css(_ name: String) -> String { look(name).css }
    func line(_ name: String) -> Double { look(name).line }

    private func look(_ raw: String) -> (css: String, line: Double) {
        let name = String(raw.filter { $0.isLetter || $0.isNumber || " -_.".contains($0) }.prefix(80)), key = name.lowercased()
        if let k = known[key] { return k }
        let r: (String, Double)
        if let l = Self.installed(name) { r = ("'\(name)',sans-serif", l) }
        else if let t = Self.twins[key] ?? (key == "calibri light" ? "Carlito" : nil), Self.folder != nil {
            needed.insert(t); r = ("'\(t)','Helvetica Neue',sans-serif", t == "Carlito" ? 1.2207 : 1.1724)
        } else if let s = Self.similar[key] { r = ("'\(s.0)','Helvetica Neue',sans-serif", s.1) }
        else { r = (key.contains("serif") && !key.contains("sans") || key.contains("roman") ? "'Times New Roman',serif" : "'Helvetica Neue',sans-serif", 1.17) }
        known[key] = r
        return r
    }

    private static func installed(_ name: String) -> Double? {
        let f = CTFontCreateWithName(name as CFString, 100, nil)
        let got = [CTFontCopyFamilyName(f), CTFontCopyFullName(f), CTFontCopyPostScriptName(f)].map { ($0 as String).lowercased() }
        guard got.contains(name.lowercased()) else { return nil }
        return Double(CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f)) / 100
    }

    /// The bundled fonts this document uses, inside the page: nothing is loaded from anywhere.
    var faces: String {
        needed.sorted().flatMap { f in [("Regular", 400, "normal"), ("Bold", 700, "normal"), ("Italic", 400, "italic"), ("BoldItalic", 700, "italic")].map { (f, $0) } }.compactMap { f, s in
            (try? Data(contentsOf: Self.folder!.appendingPathComponent("\(f)-\(s.0).ttf"))).map { "@font-face{font-family:'\(f)';font-weight:\(s.1);font-style:\(s.2);src:url(data:font/ttf;base64,\($0.base64EncodedString()))}" }
        }.joined()
    }
}
