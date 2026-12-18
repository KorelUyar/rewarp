import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing
import RewarpCore
import UniformTypeIdentifiers

enum Thumbnails {
    /// `file` may still have the wrong ending for what is in it, so this goes by content, not by name.
    static func make(_ file: URL, _ kind: Format.Kind, side: CGFloat = 96) async -> NSImage? {
        switch kind {
        case .image:
            if let s = CGImageSourceCreateWithURL(file as CFURL, nil),
               let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                  kCGImageSourceThumbnailMaxPixelSize: side * 2] as CFDictionary) { return NSImage(cgImage: i, size: .zero) }
        case .video:
            let g = AVAssetImageGenerator(asset: AVURLAsset(url: file))
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: side * 2, height: side * 2)
            if let i = try? await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image { return NSImage(cgImage: i, size: .zero) }
        default:
            let r = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail)
            if let t = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { return t.nsImage }
        }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: file.pathExtension) ?? .data)
    }
}
