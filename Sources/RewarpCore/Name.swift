import Foundation

/// What somebody asked for in the file name: `clip+5mb.mp4` or `clip.mp4+5mb`.
public struct Modifiers: Equatable, Codable, Sendable {
    public var min = false
    public var maxBytes: Int?
    public var lines: Int?          // 1080 for +1080p: the short side
    public var noBackground = false
    public var noMetadata = false
    /// The language spoken in a recording, for a transcript: `talk+de.srt`.
    public var language: String?
    /// The language to translate into: `brief.en.docx`.
    public var translate: String?

    public init() {}
    public var isEmpty: Bool { self == Modifiers() }

    /// Takes one token without its plus. false = not one of ours.
    mutating func take(_ token: String) -> Bool {
        let t = token.lowercased()
        switch t {
        case "min": min = true; return true
        case "nobg": noBackground = true; return true
        case "nometa": noMetadata = true; return true
        case "4k": lines = 2160; return true
        default: break
        }
        if t.hasSuffix("p"), let n = Int(t.dropLast()), (100...4320).contains(n) { lines = n; return true }
        for (unit, factor) in [("kb", 1_000.0), ("mb", 1_000_000.0), ("gb", 1_000_000_000.0)] where t.hasSuffix(unit) {
            let digits = t.dropLast(2)
            guard !digits.isEmpty, digits.allSatisfy({ $0.isNumber || $0 == "." }), let n = Double(digits), n > 0, n * factor < 1e13 else { return false }
            maxBytes = Int(n * factor)
            return true
        }
        return false
    }
}

/// A file name split into stem, modifiers and extension.
public struct ParsedName: Equatable, Sendable {
    public var stem: String
    public var ext: String
    public var modifiers: Modifiers

    public var format: Format? { Format(ext: ext) }
    /// The name without the modifiers, as the finished file is called.
    public var cleanName: String { modifiers.translate.map { "\(stem).\($0).\(ext)" } ?? "\(stem).\(ext)" }

    /// nil when there is no extension or nothing in front of it.
    public init?(_ name: String) {
        guard !name.hasPrefix(".") else { return nil }
        var rest = name
        var mods = Modifiers()
        rest = Self.strip(rest, into: &mods, speech: false)          // clip.mp4+5mb
        guard let dot = rest.lastIndex(of: "."), dot != rest.startIndex else { return nil }
        let e = String(rest[rest.index(after: dot)...])
        guard !e.isEmpty, e.count <= 8, e.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        var before = Self.strip(String(rest[..<dot]), into: &mods, speech: Self.spoken.contains(e.lowercased()))   // clip+5mb.mp4
        // clip.25mb.mp4: a size or a height between two dots says the same as with a plus.
        if let d = before.lastIndex(of: "."), d != before.startIndex {
            var m = mods
            let token = String(before[before.index(after: d)...])
            // «v1.2.3mb» is a version number, not a size: the stem must not end in a digit.
            if before[before.index(before: d)].isNumber == false, m.take(token), m.maxBytes != mods.maxBytes || m.lines != mods.lines { mods = m; before = String(before[..<d]) }
            // brief.en.docx: a language between two dots asks for a translation.
            else if Self.languages.contains(token.lowercased()), token.count == 2 { mods.translate = token.lowercased(); before = String(before[..<d]) }
        }
        guard !before.isEmpty else { return nil }
        stem = before
        ext = e
        modifiers = mods
    }

    /// Endings a transcript is written to: only there `+de` means a language, so «do+it.jpg» stays a name.
    private static let spoken: Set<String> = ["txt", "srt", "vtt"]
    private static let languages: Set<String> = ["de", "en", "fr", "it", "es", "pt", "nl", "sv", "da", "nb", "fi", "pl", "tr", "ru", "uk", "ja", "zh", "ko", "ar", "he", "hi", "cs", "el", "hu", "ro", "id", "th", "vi", "ms", "ca", "hr", "sk"]

    /// Cuts known `+tokens` off the end. Stops at the first one it does not know, so «me+you.jpg» stays a name.
    private static func strip(_ s: String, into mods: inout Modifiers, speech: Bool) -> String {
        var s = s
        while let plus = s.lastIndex(of: "+") {
            let token = String(s[s.index(after: plus)...])
            var m = mods
            if speech, mods.language == nil, languages.contains(token.lowercased()) { m.language = token.lowercased() }
            else { guard m.take(token) else { break } }
            mods = m
            s = String(s[..<plus])
        }
        return s
    }
}
