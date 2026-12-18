import Foundation

/// A file format Rewarp knows, named by its usual extension.
public enum Format: String, CaseIterable, Codable, Sendable {
    case jpg, png, heic, avif, tiff, gif, bmp, jp2, webp, jxl, psd, ico, icns, svg, raw
    case mp4, mov, m4v, avi, mpg
    case m4a, mp3, wav, aiff, flac, caf, aac, ogg
    case pdf
    case txt, rtf, html, doc, docx, odt, md
    case srt, vtt
    case pptx, key, xlsx, numbers, pages, csv

    public enum Kind: String, Codable, Sendable { case image, video, audio, pdf, text, office }

    public var kind: Kind {
        switch self {
        case .jpg, .png, .heic, .avif, .tiff, .gif, .bmp, .jp2, .webp, .jxl, .psd, .ico, .icns, .svg, .raw: return .image
        case .mp4, .mov, .m4v, .avi, .mpg: return .video
        case .m4a, .mp3, .wav, .aiff, .flac, .caf, .aac, .ogg: return .audio
        case .pdf: return .pdf
        case .txt, .rtf, .html, .doc, .docx, .odt, .md, .srt, .vtt: return .text
        case .pptx, .key, .xlsx, .numbers, .pages, .csv: return .office
        }
    }

    private static let aliases: [String: Format] = [
        "jpeg": .jpg, "jpe": .jpg, "heif": .heic, "hif": .heic, "tif": .tiff, "j2k": .jp2, "jpf": .jp2,
        "dng": .raw, "cr2": .raw, "cr3": .raw, "nef": .raw, "arw": .raw, "raf": .raw, "orf": .raw, "rw2": .raw,
        "mpeg": .mpg, "qt": .mov, "aif": .aiff, "aifc": .aiff, "wave": .wav, "oga": .ogg, "htm": .html, "markdown": .md, "tsv": .csv,
    ]

    public init?(ext: String) {
        let e = ext.lowercased()
        if e == "raw" { return nil }   // a kind here, not an extension anyone's camera writes
        if let f = Format(rawValue: e) ?? Self.aliases[e] { self = f } else { return nil }
    }

    /// Can macOS (or what we bundle) write it?
    public var isWritable: Bool {
        switch self {
        case .jxl, .psd, .svg, .raw, .avi, .mpg, .aac, .ogg, .md, .pptx, .key, .numbers, .pages: return false
        default: return true
        }
    }

    /// Which targets make sense for this source. Everything else is refused before the file is touched.
    public func canBecome(_ target: Format) -> Bool {
        guard target.isWritable else { return false }
        // Subtitles are only ever written from a recording.
        if [.srt, .vtt].contains(self) { return false }
        if [.srt, .vtt].contains(target) { return kind == .audio || kind == .video }
        if kind == .office || target.kind == .office {
            switch (self, target) {
            case (_, .pdf): return kind == .office
            case (.csv, .xlsx), (.xlsx, .csv): return true
            default: return false
            }
        }
        switch (kind, target.kind) {
        case (.image, .image), (.image, .pdf): return true
        case (.image, .video): return self == .gif
        case (.video, .video), (.video, .audio): return true
        case (.video, .image): return target == .gif
        case (.audio, .audio): return true
        case (.audio, .text), (.video, .text): return target == .txt
        case (.image, .text): return target == .txt && self != .ico && self != .icns
        case (.pdf, .image): return ![.ico, .icns, .gif].contains(target)
        case (.pdf, .text): return target == .txt
        case (.pdf, .pdf): return true
        case (.text, .text), (.text, .pdf): return true
        default: return false
        }
    }

    /// Can hold transparent pixels.
    var hasAlpha: Bool { [.png, .heic, .avif, .tiff, .gif, .ico, .icns, .jp2, .webp].contains(self) }
}

/// What the first bytes of a file say it is. Names lie, bytes don't.
public enum Sniffer {
    /// nil = the bytes are not conclusive (plain text, zip-based documents, camera raw).
    public static func format(of url: URL) -> Format? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 64), d.count >= 4 else { return nil }
        return format(head: [UInt8](d))
    }

    static func format(head b: [UInt8]) -> Format? {
        func has(_ bytes: [UInt8], at o: Int = 0) -> Bool { b.count >= o + bytes.count && Array(b[o..<o + bytes.count]) == bytes }
        func text(_ s: String, at o: Int = 0) -> Bool { has(Array(s.utf8), at: o) }
        if has([0xFF, 0xD8, 0xFF]) { return .jpg }
        if has([0x89, 0x50, 0x4E, 0x47]) { return .png }
        if text("GIF8") { return .gif }
        if text("RIFF") {
            if text("WEBP", at: 8) { return .webp }
            if text("WAVE", at: 8) { return .wav }
            if text("AVI ", at: 8) { return .avi }
            return nil
        }
        if text("%PDF") { return .pdf }
        if text("{\\rtf") { return .rtf }
        if text("8BPS") { return .psd }
        if text("icns") { return .icns }
        if has([0, 0, 1, 0]) { return .ico }
        if text("BM") && b.count >= 10 && has([0, 0, 0, 0], at: 6) { return .bmp }
        if text("fLaC") { return .flac }
        if text("caff") { return .caf }
        if text("OggS") { return .ogg }
        if text("FORM") { return .aiff }
        if text("ID3") { return .mp3 }
        if b[0] == 0xFF, b[1] & 0xF6 == 0xF0 { return .aac }
        if b[0] == 0xFF, b[1] & 0xE6 == 0xE2 { return .mp3 }
        if has([0xFF, 0x0A]) || text("JXL ", at: 4) { return .jxl }
        if text("jP  ", at: 4) { return .jp2 }
        if text("ftyp", at: 4), b.count >= 12 {
            let brand = String(decoding: b[8..<12], as: UTF8.self)
            switch brand {
            case "qt  ": return .mov
            case "M4A ", "M4B ": return .m4a
            case "M4V ", "M4VH", "M4VP": return .m4v
            case "avif", "avis": return .avif
            case "heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1": return .heic
            case "crx ": return .raw
            default: return .mp4
            }
        }
        if text("moov", at: 4) || text("mdat", at: 4) || text("wide", at: 4) { return .mov }
        return nil
    }
}

extension Sniffer {
    /// Is the file all there? macOS decodes half a photo without a word and paints the rest grey.
    static func isWhole(_ url: URL, _ format: Format) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url), let size = try? h.seekToEnd() else { return false }
        defer { try? h.close() }
        func read(_ at: UInt64, _ n: Int) -> Data { (try? h.seek(toOffset: at)) != nil ? (try? h.read(upToCount: n)) ?? Data() : Data() }
        switch format {
        case .jpg, .png:
            // The end mark sits at the end, or before whatever a camera hung behind the picture.
            let mark = format == .jpg ? Data([0xFF, 0xD9]) : Data("IEND".utf8)
            let tail: UInt64 = 4 << 20
            return read(size > tail ? size - tail : 0, Int(tail)).range(of: mark, options: .backwards) != nil
        case .webp, .wav, .avi:
            let head = [UInt8](read(0, 8))                                      // RIFF says how long it is
            guard head.count == 8 else { return false }
            let length = head[4..<8].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            return length == 0 || length >= 0xFFFF_FFF0 || length + 8 <= size + 1        // 0 and -1: written as a stream
        case .heic, .avif, .mp4, .mov, .m4v, .m4a:
            var at: UInt64 = 0
            while at < size {
                let head = [UInt8](read(at, 16))
                guard head.count >= 8 else { return at > 0 && head.allSatisfy { $0 == 0 } }
                var length = head[0..<4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                if length == 0 { return true }                                  // runs to the end
                if length == 1 { guard head.count == 16 else { return false }; length = head[8..<16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) } }
                guard length >= 8, length <= size - at else { return false }
                at += length
            }
            return true
        default: return true
        }
    }
}
