import Foundation

/// Markdown as people write it in notes and READMEs, turned into plain HTML: headings, paragraphs, lists, quotes,
/// code, tables, rules, links, bold and italic. Raw HTML in the file is shown as text, never run.
enum Markdown {
    static func html(_ source: String, title: String) -> String {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var out: [String] = [], i = 0
        var paragraph: [String] = []
        func flush() { if !paragraph.isEmpty { out.append("<p>" + paragraph.map(inline).joined(separator: " ") + "</p>"); paragraph = [] } }

        while i < lines.count {
            let line = lines[i], t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { flush(); i += 1; continue }
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix(3)); var code: [String] = []; i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) { code.append(escape(lines[i])); i += 1 }
                out.append("<pre><code>" + code.joined(separator: "\n") + "</code></pre>"); i += 1; continue
            }
            if let level = heading(t) {
                flush()
                let text = t.dropFirst(level).trimmingCharacters(in: CharacterSet(charactersIn: " #"))
                out.append("<h\(level)>\(inline(text))</h\(level)>"); i += 1; continue
            }
            if t.count >= 3, Set(t.replacingOccurrences(of: " ", with: "")).count == 1, "-*_".contains(t.first!) {
                flush(); out.append("<hr>"); i += 1; continue
            }
            if t.hasPrefix(">") {
                flush(); var quote: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    quote.append(String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(in: .whitespaces)); i += 1
                }
                out.append("<blockquote>" + html(quote.joined(separator: "\n"), title: "").body + "</blockquote>"); continue
            }
            if t.hasPrefix("|"), i + 1 < lines.count, isRule(lines[i + 1]) {
                flush()
                let head = cells(t); i += 2
                var rows: [[String]] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") { rows.append(cells(lines[i])); i += 1 }
                out.append("<table><thead><tr>" + head.map { "<th>\(inline($0))</th>" }.joined() + "</tr></thead><tbody>"
                           + rows.map { "<tr>" + $0.map { "<td>\(inline($0))</td>" }.joined() + "</tr>" }.joined() + "</tbody></table>")
                continue
            }
            if let kind = item(t) {
                flush()
                var items: [String] = []
                while i < lines.count {
                    let l = lines[i].trimmingCharacters(in: .whitespaces)
                    if let k = item(l), k.ordered == kind.ordered { items.append(String(l.dropFirst(k.marker))); i += 1 }
                    else if !l.isEmpty, lines[i].hasPrefix("  "), !items.isEmpty { items[items.count - 1] += " " + l; i += 1 }
                    else { break }
                }
                let tag = kind.ordered ? "ol" : "ul"
                out.append("<\(tag)>" + items.map { "<li>\(task(inline($0.trimmingCharacters(in: .whitespaces))))</li>" }.joined() + "</\(tag)>")
                continue
            }
            paragraph.append(t); i += 1
        }
        flush()
        let body = out.joined(separator: "\n")
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>\(escape(title))</title></head><body>\n\(body)\n</body></html>\n"
    }

    private static func heading(_ t: String) -> Int? {
        let n = t.prefix(while: { $0 == "#" }).count
        return (1...6).contains(n) && (t.count == n || t.dropFirst(n).first == " ") ? n : nil
    }

    private static func item(_ t: String) -> (ordered: Bool, marker: Int)? {
        if let f = t.first, "-*+".contains(f), t.dropFirst().first == " " { return (false, 2) }
        let digits = t.prefix(while: \.isNumber).count
        if digits > 0, digits < 10, t.dropFirst(digits).hasPrefix(". ") || t.dropFirst(digits).hasPrefix(") ") { return (true, digits + 2) }
        return nil
    }

    private static func task(_ s: String) -> String {
        if s.hasPrefix("[ ] ") { return "☐ " + s.dropFirst(4) }
        if s.hasPrefix("[x] ") || s.hasPrefix("[X] ") { return "☑ " + s.dropFirst(4) }
        return s
    }

    private static func isRule(_ l: String) -> Bool {
        let t = l.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("|") && t.contains("-") && t.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ l: String) -> [String] {
        var t = l.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Code, links, bold, italic, strike. Code spans are cut out first so nothing inside them is touched.
    static func inline(_ raw: String) -> String {
        var s = escape(raw), codes: [String] = []
        s = replace(s, #"`([^`]+)`"#) { m in codes.append("<code>\(m[1])</code>"); return "\u{E000}\(codes.count - 1)\u{E001}" }
        s = replace(s, #"!\[([^\]]*)\]\(([^)\s]+)[^)]*\)"#) { m in m[1] }                       // pictures: the words, no fetching
        s = replace(s, #"\[([^\]]+)\]\(([^)\s]+)[^)]*\)"#) { m in
            let href = m[2].lowercased().hasPrefix("http") || m[2].lowercased().hasPrefix("mailto:") ? m[2] : "#"
            return "<a href=\"\(href)\">\(m[1])</a>"
        }
        s = replace(s, #"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#) { m in "<strong>\(m[2])</strong>" }
        s = replace(s, #"(?<![\*\w])([\*_])(?=\S)(.+?)(?<=\S)\1(?![\*\w])"#) { m in "<em>\(m[2])</em>" }
        s = replace(s, #"~~(.+?)~~"#) { m in "<del>\(m[1])</del>" }
        s = replace(s, "\u{E000}(\\d+)\u{E001}") { m in codes[Int(m[1])!] }
        return s
    }

    private static func replace(_ s: String, _ pattern: String, _ f: ([String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = "", at = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: at, length: m.range.location - at))
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            out += f(groups)
            at = m.range.location + m.range.length
        }
        return out + ns.substring(from: at)
    }
}

private extension String {
    /// The inside of <body>, for nesting (quotes).
    var body: String {
        guard let a = range(of: "<body>\n"), let b = range(of: "\n</body>", options: .backwards) else { return self }
        return String(self[a.upperBound..<b.lowerBound])
    }
}
