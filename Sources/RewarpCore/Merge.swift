import AppKit
import Foundation
import ImageIO
import PDFKit

/// A folder renamed to `Scans.pdf` becomes one PDF of its pictures and PDFs, in the order Finder shows them.
/// The folder itself is named back and stays as it was: nothing in it is changed or removed.
enum Merge {
    static let limitFiles = 2_000
    static let limitBytes: Int64 = 4_000_000_000

    /// The files that go in: pictures and PDFs directly in the folder, no hidden ones, no links, nothing from subfolders.
    static func sources(_ folder: URL) throws -> [(URL, Format)] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { throw RewarpError.noPermission }
        var out: [(URL, Format)] = [], bytes: Int64 = 0
        for name in names.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) where !name.hasPrefix(".") {
            let u = folder.appendingPathComponent(name)
            var s = stat()
            guard lstat(u.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { continue }
            guard let f = Sniffer.format(of: u) ?? Format(ext: u.pathExtension), f.kind == .image || f == .pdf else { continue }
            bytes += Int64(s.st_size)
            out.append((u, f))
            guard out.count <= limitFiles, bytes <= limitBytes else { throw RewarpError.tooBig }
        }
        guard !out.isEmpty else { throw RewarpError.emptyFolder }
        return out
    }

    static func pdf(_ files: [(URL, Format)], output: URL, progress: Progress) throws {
        let doc = PDFDocument()
        for (i, (u, f)) in files.enumerated() {
            try autoreleasepool {
                if f == .pdf {
                    guard let d = PDFDocument(url: u), !d.isLocked else { throw RewarpError.protectedPart(u.lastPathComponent) }
                    for p in 0..<d.pageCount { if let page = d.page(at: p) { doc.insert(page, at: doc.pageCount) } }
                } else {
                    guard let image = picture(u) else { throw RewarpError.unreadablePart(u.lastPathComponent) }
                    // A page as wide as A4, as tall as the picture needs: scans and photos keep their shape.
                    let w = 595.0, h = (w * Double(image.height) / Double(image.width)).rounded()
                    guard let page = PDFPage(image: NSImage(cgImage: image, size: NSSize(width: w, height: h)),
                                             options: [.mediaBox: CGRect(x: 0, y: 0, width: w, height: h), .compressionQuality: 0.85]) else {
                        throw RewarpError.unreadablePart(u.lastPathComponent)
                    }
                    doc.insert(page, at: doc.pageCount)
                }
            }
            progress(Double(i + 1) / Double(files.count) * 0.9)
        }
        guard doc.pageCount > 0, doc.write(to: output) else { throw RewarpError.failed("pdf") }
        progress(1)
    }

    /// The picture upright, at most 4000 pixels on its long side.
    private static func picture(_ u: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, CGImageSourceGetPrimaryImageIndex(s), [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                                              kCGImageSourceThumbnailMaxPixelSize: 4000] as CFDictionary)
    }
}
