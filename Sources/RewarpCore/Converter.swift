import Foundation

public typealias Progress = @Sendable (Double) -> Void

/// One conversion: reads `input`, writes `output`. Never touches the input.
public enum Converter {
    public struct Result: Sendable {
        /// A folder with all pages, when a PDF had more than one.
        public var pages: URL?
        /// The streams were only moved into a new container: not a single picture was encoded again.
        public var repackaged = false
    }

    /// Says no early, before anything is copied or decoded.
    public static func check(from: Format, to: Format, mods: Modifiers) throws {
        if mods.translate != nil {
            var rest = mods; rest.translate = nil; rest.language = nil
            guard Translate.possible(from: from, to: to) else { throw RewarpError.unsupported(from: from, to: to) }
            guard rest.isEmpty else { throw RewarpError.modifierNotPossible }
            // Before a picture is read or a recording written down: on macOS 14 and 15 it would only fail at the end.
            guard NewMac.hasTranslation else { throw RewarpError.needsNewerMac(.translation) }
            return
        }
        guard from.canBecome(to), from != to || !mods.isEmpty else { throw RewarpError.unsupported(from: from, to: to) }
        if (from.kind == .audio || from.kind == .video) && to.kind == .text, !NewMac.hasTranslation { throw RewarpError.needsNewerMac(.transcript) }
        let picture = to.kind == .image && (from.kind == .image || from.kind == .pdf)
        let moving = from.kind == .video && to.kind == .video
        if mods.noBackground, !(from.kind == .image && to.kind == .image) { throw RewarpError.modifierNotPossible }
        if mods.lines != nil, !(picture || moving || to == .gif) { throw RewarpError.modifierNotPossible }
        if mods.maxBytes != nil, !(picture && to != .ico && to != .icns || moving || to == .m4a || to == .mp3) { throw RewarpError.modifierNotPossible }
        if mods.min, !(picture || moving || to == .m4a || to == .mp3 || (from.kind == .image && to == .pdf)) { throw RewarpError.modifierNotPossible }
        if mods.noMetadata, from.kind == .pdf || from.kind == .text || to.kind == .text { throw RewarpError.modifierNotPossible }
        if mods.language != nil, !((from.kind == .audio || from.kind == .video) && to.kind == .text) { throw RewarpError.modifierNotPossible }
    }

    public static func convert(_ input: URL, from: Format, to: Format, mods: Modifiers, output: URL, progress: @escaping Progress) async throws -> Result {
        try check(from: from, to: to, mods: mods)
        guard Sniffer.isWhole(input, from) else { throw RewarpError.unreadable }
        var result = Result()
        if let language = mods.translate, from.kind != .audio, from.kind != .video {
            let scratch = output.deletingLastPathComponent()
            var plain = mods; plain.translate = nil
            if from.kind == .image {
                let read = scratch.appendingPathComponent("read.txt")
                defer { try? FileManager.default.removeItem(at: read) }
                try ImageConverter.read(input, output: read) { progress(0.4 * $0) }
                try await Translate.file(read, .txt, to: language, output: output) { progress(0.4 + 0.6 * $0) }
            } else if from == to {
                try await Translate.file(input, from, to: language, output: output, progress: progress)
            } else {
                let step = scratch.appendingPathComponent("translated.\(from.rawValue)")
                defer { try? FileManager.default.removeItem(at: step) }
                try await Translate.file(input, from, to: language, output: step) { progress(0.6 * $0) }
                return try await convert(step, from: from, to: to, mods: plain, output: output) { progress(0.6 + 0.4 * $0) }
            }
            return result
        }
        switch from.kind {
        case .audio where to.kind == .text, .video where to.kind == .text:
            try await Transcript.write(input, from: from, to: to, mods: mods, output: output, progress: progress)
        case .image where to == .txt: try ImageConverter.read(input, output: output, progress: progress)
        case .image: try ImageConverter.convert(input, from: from, to: to, mods: mods, output: output, progress: progress)
        case .video, .audio: result.repackaged = try await MediaConverter.convert(input, from: from, to: to, mods: mods, output: output, progress: progress)
        case .office: try Office.convert(input, from: from, to: to, output: output, progress: progress)
        case .text: try DocumentConverter.convertText(input, from: from, to: to, output: output, progress: progress)
        case .pdf:
            let folder = output.deletingLastPathComponent().appendingPathComponent("pages", isDirectory: true)
            if try DocumentConverter.convertPDF(input, to: to, mods: mods, output: output, pagesFolder: folder, progress: progress) { result.pages = folder }
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
        guard size > 0 else { throw RewarpError.failed("empty") }
        return result
    }
}
