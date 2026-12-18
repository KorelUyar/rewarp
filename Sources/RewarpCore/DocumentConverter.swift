import AppKit
import Foundation
import PDFKit
import Vision

public enum DocumentConverter {
    // MARK: text documents

    private static let textutil: [Format: String] = [.txt: "txt", .rtf: "rtf", .html: "html", .doc: "doc", .docx: "docx", .odt: "odt"]

    static func convertText(_ input: URL, from: Format, to: Format, output: URL, progress: @escaping Progress) throws {
        if from == .md {
            // Markdown becomes a web page first; every other ending is made from that page.
            guard let data = try? Data(contentsOf: input), data.count < 50_000_000, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
            else { throw RewarpError.unreadable }
            let page = Markdown.html(text, title: input.deletingPathExtension().lastPathComponent)
            if to == .html { try page.write(to: output, atomically: false, encoding: .utf8); progress(1); return }
            if to == .txt { try text.write(to: output, atomically: false, encoding: .utf8); progress(1); return }
            let step = output.deletingLastPathComponent().appendingPathComponent("markdown.html")
            try page.write(to: step, atomically: false, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: step) }
            return try convertText(step, from: .html, to: to, output: output, progress: progress)
        }
        guard let source = textutil[from] else { throw RewarpError.unreadable }
        if to == .pdf, from == .docx {
            // A Word file with a password is another kind of file inside.
            if let h = try? FileHandle(forReadingFrom: input), let d = try? h.read(upToCount: 4), d == Data([0xD0, 0xCF, 0x11, 0xE0]) { throw RewarpError.protected }
            guard let doc = WordDocument(input) else { throw RewarpError.unreadable }
            try PagePrinter.write(doc, to: output, scratch: output.deletingLastPathComponent(), progress: progress)
        } else if to == .pdf {
            // Apple's converter reads the older kinds and hands them on as Word files; the pages are made the same way.
            let step = output.deletingLastPathComponent().appendingPathComponent("step.docx")
            try run(input, source, "docx", step)
            defer { try? FileManager.default.removeItem(at: step) }
            progress(0.2)
            guard let doc = WordDocument(step, paper: Locale.current.measurementSystem == .us ? nil : (595.3, 841.9)) else { throw RewarpError.unreadable }
            try PagePrinter.write(doc, to: output, scratch: output.deletingLastPathComponent(), progress: progress)
        } else {
            guard let target = textutil[to] else { throw RewarpError.unsupported(from: from, to: to) }
            try run(input, source, target, output)
        }
        progress(1)
    }

    /// Apple's own converter, in its own process and with -noload: a document can't fetch anything from the web.
    private static func run(_ input: URL, _ from: String, _ to: String, _ output: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        var args = ["-convert", to, "-format", from, "-noload", "-nostore", "-output", output.path]
        if from == "txt" { args += ["-inputencoding", "UTF-8"] }
        if to == "txt" || to == "html" { args += ["-encoding", "UTF-8"] }
        p.arguments = args + ["--", input.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: output.path) else { throw RewarpError.unreadable }
    }

    // MARK: PDF

    /// Returns files that belong next to the output: the further pages.
    static func convertPDF(_ input: URL, to: Format, mods: Modifiers, output: URL, pagesFolder: URL, progress: Progress) throws -> Bool {
        guard let doc = PDFDocument(url: input) else { throw RewarpError.unreadable }
        guard !doc.isLocked else { throw RewarpError.protected }
        guard doc.pageCount > 0 else { throw RewarpError.unreadable }
        if to == .txt { try text(of: doc, progress: progress).write(to: output, atomically: false, encoding: .utf8); return false }
        guard to.kind == .image else { throw RewarpError.modifierNotPossible }
        for i in 0..<doc.pageCount {
            try autoreleasepool {
                guard let page = doc.page(at: i), let image = render(page, lines: mods.lines) else { throw RewarpError.unreadable }
                if i == 0 { try ImageConverter.write(image, props: [:], to: to, mods: mods, source: 0, output: output) }
                if doc.pageCount > 1 {
                    try FileManager.default.createDirectory(at: pagesFolder, withIntermediateDirectories: true)
                    let file = pagesFolder.appendingPathComponent("\(i + 1).\(output.pathExtension)")
                    if i == 0 { try FileManager.default.copyItem(at: output, to: file) }
                    else { try ImageConverter.write(image, props: [:], to: to, mods: mods, source: 0, output: file) }
                }
                progress(Double(i + 1) / Double(doc.pageCount))
            }
        }
        return doc.pageCount > 1
    }

    /// 200 dpi on white, or the asked-for short side.
    private static func render(_ page: PDFPage, lines: Int?) -> CGImage? {
        let box = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let k = min(lines.map { Double($0) / min(size.width, size.height) } ?? 200 / 72, 10_000 / max(size.width, size.height))
        let w = Int(size.width * k), h = Int(size.height * k)
        guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        c.scaleBy(x: k, y: k)
        page.draw(with: .cropBox, to: c)
        return c.makeImage()
    }

    /// Loads the text recognition once with a tiny picture.
    public static func warmUp() {
        guard let c = CGContext(data: nil, width: 200, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let image = c.makeImage() else { return }
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image).perform([r])
    }

    /// The text in the file; pages that are only a scan are read with Vision.
    private static func text(of doc: PDFDocument, progress: Progress) throws -> String {
        var pages: [String] = []
        for i in 0..<doc.pageCount {
            autoreleasepool {
                guard let page = doc.page(at: i) else { return }
                var s = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if s.isEmpty, let image = render(page, lines: nil) {
                    let r = VNRecognizeTextRequest()
                    r.recognitionLevel = .accurate
                    r.automaticallyDetectsLanguage = true
                    try? VNImageRequestHandler(cgImage: image).perform([r])
                    s = (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                }
                pages.append(s)
                progress(Double(i + 1) / Double(doc.pageCount))
            }
        }
        let all = pages.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !all.isEmpty else { throw RewarpError.unreadable }
        return all + "\n"
    }
}
