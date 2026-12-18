import Compression
import Foundation

/// Reads a zip archive in memory, only what an Office file needs. Everything is bounded: a small file can't claim gigabytes.
struct Zip {
    private struct Entry { let method: UInt16, packed: Int, size: Int, at: Int }
    private let d: Data
    private var entries: [String: Entry] = [:]
    static let limit = 400_000_000

    init?(_ url: URL) {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe), d.count > 22 else { return nil }
        self.d = d
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        var e = d.count - 22
        let stop = max(0, e - 65_535)
        while e >= stop, u32(e) != 0x0605_4b50 { e -= 1 }
        guard e >= stop else { return nil }
        var p = u32(e + 16), total = 0
        for _ in 0..<u16(e + 10) {
            guard p + 46 <= d.count, u32(p) == 0x0201_4b50 else { return nil }
            let n = u16(p + 28), next = p + 46 + n + u16(p + 30) + u16(p + 32)
            guard next <= d.count else { return nil }
            let size = u32(p + 24)
            total += size
            guard total <= Self.limit else { return nil }
            entries[String(decoding: d[p + 46..<p + 46 + n], as: UTF8.self)] = Entry(method: UInt16(u16(p + 10)), packed: u32(p + 20), size: size, at: u32(p + 42))
            p = next
        }
    }

    var names: [String] { Array(entries.keys) }

    func read(_ name: String) -> Data? {
        guard let e = entries[name], e.at + 30 <= d.count, d[e.at] == 0x50, d[e.at + 1] == 0x4B else { return nil }
        let from = e.at + 30 + (Int(d[e.at + 26]) | Int(d[e.at + 27]) << 8) + (Int(d[e.at + 28]) | Int(d[e.at + 29]) << 8)
        guard from + e.packed <= d.count else { return nil }
        let raw = d.subdata(in: from..<from + e.packed)
        if e.method == 0 { return raw }
        guard e.method == 8, e.size > 0 else { return e.size == 0 ? Data() : nil }
        var out = Data(count: e.size)
        let n = out.withUnsafeMutableBytes { o in raw.withUnsafeBytes { i in
            compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, e.size, i.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
        } }
        return n == e.size ? out : nil
    }
}

/// A piece of XML, names without their prefix.
final class Node {
    let name: String
    let attrs: [String: String]
    fileprivate(set) var kids: [Node] = []
    fileprivate(set) var text = ""
    init(_ n: String, _ a: [String: String] = [:]) { name = n; attrs = a }

    subscript(_ child: String) -> Node? { kids.first { $0.name == child } }
    func all(_ child: String) -> [Node] { kids.filter { $0.name == child } }
    /// `w:val`, the one attribute most elements have.
    var val: String? { attrs["val"] }
    func num(_ a: String) -> Double? { attrs[a].flatMap(Double.init).flatMap { $0.isFinite && abs($0) < 1e9 ? $0 : nil } }
    func find(_ n: String) -> Node? { for k in kids { if k.name == n { return k }; if let f = k.find(n) { return f } }; return nil }
    /// Word's on/off elements: there and not switched off.
    func on(_ n: String) -> Bool? { self[n].map { !["0", "false", "off", "none"].contains($0.val ?? "1") } }

    static func parse(_ d: Data?) -> Node? {
        // Office files never have a document type; it is only good for entity tricks.
        guard let d, d.range(of: Data("<!DOCTYPE".utf8)) == nil else { return nil }
        let p = XMLParser(data: d), t = Tree()
        p.delegate = t; p.shouldResolveExternalEntities = false
        return p.parse() ? t.root : nil
    }

    private final class Tree: NSObject, XMLParserDelegate {
        var root: Node?, stack: [Node] = []
        static func local(_ s: String) -> String { s.lastIndex(of: ":").map { String(s[s.index(after: $0)...]) } ?? s }
        func parser(_ p: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String: String]) {
            guard stack.count < 400 else { p.abortParsing(); return }
            let node = Node(Self.local(n), Dictionary(a.map { (Self.local($0.key), $0.value) }, uniquingKeysWith: { x, _ in x }))
            if let top = stack.last { top.kids.append(node) } else { root = node }
            stack.append(node)
        }
        func parser(_ p: XMLParser, didEndElement n: String, namespaceURI: String?, qualifiedName q: String?) { stack.removeLast() }
        func parser(_ p: XMLParser, foundCharacters s: String) { stack.last?.text += s }
    }
}
