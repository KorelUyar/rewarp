import AppKit
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

enum ImageConverter {
    static func type(_ f: Format) -> CFString? {
        switch f {
        case .jpg: return "public.jpeg" as CFString
        case .png: return "public.png" as CFString
        case .heic: return "public.heic" as CFString
        case .avif: return "public.avif" as CFString
        case .tiff: return "public.tiff" as CFString
        case .gif: return "com.compuserve.gif" as CFString
        case .bmp: return "com.microsoft.bmp" as CFString
        case .jp2: return "public.jpeg-2000" as CFString
        case .ico: return "com.microsoft.ico" as CFString
        case .icns: return "com.apple.icns" as CFString
        default: return nil
        }
    }

    private static let lossy: Set<Format> = [.jpg, .heic, .avif, .jp2, .webp]

    static func convert(_ input: URL, from: Format, to: Format, mods: Modifiers, output: URL, progress: @escaping Progress) throws {
        if from == .gif, to == .mp4 || to == .mov || to == .m4v {
            try MediaConverter.gifToVideo(input, to: to, output: output, progress: progress)
            return
        }
        if from == .svg { try write(render(svg: input, lines: mods.lines), props: [:], to: to, mods: mods, source: 0, output: output); return }
        guard let src = CGImageSourceCreateWithURL(input as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { throw from == .raw ? RewarpError.unknownCodec : .unreadable }
        progress(0.15)
        let props = CGImageSourceCopyPropertiesAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), nil) as? [CFString: Any] ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard w > 0, h > 0 else { throw from == .raw ? RewarpError.unknownCodec : .unreadable }

        if to == .pdf { try pdf(src, mods: mods, output: output); return }

        // Animated GIF with only a resize or size limit would lose its frames below: say no instead.
        if from == .gif, to == .gif, CGImageSourceGetCount(src) > 1 { throw RewarpError.modifierNotPossible }

        // Only the facts out, the pixels untouched: same size and quality, no new compression.
        var only = mods; only.noMetadata = false
        if mods.noMetadata, only.isEmpty, from == to, let t = type(to), let dst = CGImageDestinationCreateWithURL(output as CFURL, t, 1, nil) {
            let meta = CGImageMetadataCreateMutable()
            if let o = props[kCGImagePropertyOrientation] { CGImageMetadataSetValueMatchingImageProperty(meta, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation, o as CFTypeRef) }
            let options = [kCGImageDestinationMetadata: meta, kCGImageDestinationMergeMetadata: false,
                           kCGImageMetadataShouldExcludeGPS: true, kCGImageMetadataShouldExcludeXMP: true] as CFDictionary
            if CGImageDestinationCopyImageSource(dst, src, options, nil) { progress(1); return }
            try? FileManager.default.removeItem(at: output)
        }

        let alpha = props[kCGImagePropertyHasAlpha] as? Bool ?? false
        let straight = mods.isEmpty && (lossy.contains(to) || to == .tiff) && from != .raw && !(alpha && !to.hasAlpha)
        if straight, let t = type(to), let dst = CGImageDestinationCreateWithURL(output as CFURL, t, 1, nil) {
            // Straight through: pixels, colour profile, orientation, EXIF and the HDR gain map stay.
            CGImageDestinationAddImageFromSource(dst, src, CGImageSourceGetPrimaryImageIndex(src), [
                kCGImageDestinationLossyCompressionQuality: defaultQuality(to),
                kCGImageDestinationPreserveGainMap: true,
            ] as CFDictionary)
            if CGImageDestinationFinalize(dst) { progress(1); return }
        }

        var long = max(w, h)
        if let lines = mods.lines, min(w, h) > lines { long = Int((Double(long) * Double(lines) / Double(min(w, h))).rounded()) }
        guard var image = pixels(src, long: long) else { throw RewarpError.unreadable }
        progress(0.4)
        if mods.noBackground { image = try cutOut(image) }
        progress(0.7)
        try write(image, props: mods.noMetadata ? [:] : kept(props), to: to, mods: mods, source: size(input), output: output)
        progress(1)
    }

    /// The text in a picture (a photo of a board, a screenshot, a scan), read on this Mac with Vision.
    static func read(_ input: URL, output: URL, progress: @escaping Progress) throws {
        guard let src = CGImageSourceCreateWithURL(input as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { throw RewarpError.unreadable }
        let i = CGImageSourceGetPrimaryImageIndex(src)
        let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any] ?? [:]
        let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard w > 0, h > 0 else { throw RewarpError.unreadable }
        // Very large scans are read at a size Vision likes; the turn the camera noted is applied first.
        guard let image = pixels(src, long: min(max(w, h), 6000)) else { throw RewarpError.unreadable }
        progress(0.2)
        let r = VNRecognizeTextRequest()
        r.recognitionLevel = .accurate
        r.automaticallyDetectsLanguage = true
        r.usesLanguageCorrection = true
        do { try VNImageRequestHandler(cgImage: image).perform([r]) } catch { throw RewarpError.unreadable }
        let lines = (r.results ?? []).compactMap { o in o.topCandidates(1).first.map { (o.boundingBox, $0.string) } }
        guard !lines.isEmpty else { throw RewarpError.noText }
        // Lines that sit far below the one before start a new paragraph.
        var out = "", last: CGRect?
        for (box, s) in lines {
            if let l = last { out += l.minY - box.maxY > box.height * 0.9 ? "\n\n" : "\n" }
            out += s
            last = box
        }
        try (out + "\n").write(to: output, atomically: false, encoding: .utf8)
        progress(1)
    }

    private static func size(_ u: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0 }
    private static func defaultQuality(_ f: Format) -> Double { 0.85 }

    /// Decoded, turned upright, at most `long` pixels on the long side.
    private static func pixels(_ src: CGImageSource, long: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(src, CGImageSourceGetPrimaryImageIndex(src), [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: long,
        ] as CFDictionary)
    }

    /// The facts worth keeping once the pixels are upright (date, camera, place, credits); the old orientation is not.
    private static func kept(_ p: [CFString: Any]) -> [CFString: Any] {
        var out: [CFString: Any] = [:]
        for k in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            if let v = p[k] { out[k] = v }
        }
        if var t = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            t[kCGImagePropertyTIFFOrientation] = 1
            out[kCGImagePropertyTIFFDictionary] = t
        }
        out[kCGImagePropertyOrientation] = 1
        return out
    }

    private static func encode(_ image: CGImage, props: [CFString: Any], as f: Format, quality: Double) throws -> Data {
        if f == .webp { return try WebP.encode(scaled(image, long: WebP.longest), props: props, quality: quality) }
        guard let t = type(f) else { throw RewarpError.unsupported(from: nil, to: f) }
        let data = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(data, t, 1, nil) else { throw RewarpError.unsupported(from: nil, to: f) }
        var p = props
        if lossy.contains(f) { p[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dst, image, p as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { throw RewarpError.failed("encode") }
        return data as Data
    }

    static func write(_ source: CGImage, props: [CFString: Any], to f: Format, mods: Modifiers, source size: Int, output: URL) throws {
        if f == .pdf { try pdf([source], output: output); return }
        if f == .ico || f == .icns { try icon(source, f, output); return }
        var image = f.hasAlpha ? source : flatten(source)
        if let limit = mods.maxBytes {
            try fit(image, props: props, f, limit: limit, floor: 0.3).write(to: output)
            return
        }
        if mods.min {
            // Small but still good on a screen. And the promise of «min» is a file smaller than the one you had:
            // a HEIC is already tight, so its JPEG may need fewer pixels to keep that promise.
            image = scaled(image, long: 2560)
            let data = try encode(image, props: props, as: f, quality: f == .jpg ? 0.68 : 0.55)
            let promise = size * 7 / 10
            if size > 0, lossy.contains(f), data.count > promise, let less = try? fit(image, props: props, f, limit: promise, floor: 0.5) { try less.write(to: output) }
            else if !lossy.contains(f), size > 0, data.count > size * 9 / 10 { throw RewarpError.noSmaller }   // a promise it can't keep
            else { try data.write(to: output) }
            return
        }
        try encode(image, props: props, as: f, quality: defaultQuality(f)).write(to: output)
    }

    /// The best quality that stays under the limit; below `floor` fewer pixels look better than more blur.
    private static func fit(_ image: CGImage, props: [CFString: Any], _ f: Format, limit: Int, floor: Double) throws -> Data {
        var img = image
        while true {
            if lossy.contains(f) {
                let best = try encode(img, props: props, as: f, quality: 0.92)
                if best.count <= limit { return best }
                var good: Data?
                var lo = floor, hi = 0.92
                let least = try encode(img, props: props, as: f, quality: floor)
                if least.count <= limit {
                    good = least
                    for _ in 0..<6 {
                        let mid = (lo + hi) / 2
                        let d = try encode(img, props: props, as: f, quality: mid)
                        if d.count <= limit { good = d; lo = mid } else { hi = mid }
                    }
                }
                if let good { return good }
            } else {
                let d = try encode(img, props: props, as: f, quality: 1)
                if d.count <= limit { return d }
            }
            let long = max(img.width, img.height)
            guard long > 64 else { throw RewarpError.tooSmallTarget }
            img = scaled(image, long: Int(Double(long) * 0.8))
        }
    }

    private static func context(_ w: Int, _ h: Int, like image: CGImage, opaque: Bool) -> CGContext? {
        let rgb = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: rgb,
                          bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)
        c?.interpolationQuality = .high
        return c
    }

    private static func scaled(_ image: CGImage, long: Int) -> CGImage {
        let now = max(image.width, image.height)
        guard now > long else { return image }
        let k = Double(long) / Double(now)
        let w = max(1, Int(Double(image.width) * k)), h = max(1, Int(Double(image.height) * k))
        guard let c = context(w, h, like: image, opaque: opaque(image)) else { return image }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage() ?? image
    }

    private static func opaque(_ i: CGImage) -> Bool { [.none, .noneSkipFirst, .noneSkipLast].contains(i.alphaInfo) }

    /// Transparent parts become white, not black.
    static func flatten(_ image: CGImage) -> CGImage {
        guard !opaque(image), let c = context(image.width, image.height, like: image, opaque: true) else { return image }
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fill(r)
        c.draw(image, in: r)
        return c.makeImage() ?? image
    }

    private static func cutOut(_ image: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        do { try handler.perform([request]) } catch { throw RewarpError.failed("vision") }
        guard let found = request.results?.first, !found.allInstances.isEmpty else { throw RewarpError.noSubject }
        let buffer = try found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false)
        let ci = CIImage(cvPixelBuffer: buffer)
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let out = CIContext().createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: space) else { throw RewarpError.failed("vision") }
        return out
    }

    private static func icon(_ image: CGImage, _ f: Format, _ output: URL) throws {
        let sizes = f == .ico ? [256, 128, 64, 48, 32, 16] : [1024, 512, 256, 128, 64, 32, 16]
        guard let t = type(f), let dst = CGImageDestinationCreateWithURL(output as CFURL, t, sizes.count, nil) else { throw RewarpError.failed("encode") }
        for s in sizes {
            guard let c = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            c.interpolationQuality = .high
            let k = Double(s) / Double(max(image.width, image.height))
            let w = Double(image.width) * k, h = Double(image.height) * k
            c.draw(image, in: CGRect(x: (Double(s) - w) / 2, y: (Double(s) - h) / 2, width: w, height: h))
            if let i = c.makeImage() { CGImageDestinationAddImage(dst, i, nil) }
        }
        guard CGImageDestinationFinalize(dst) else { throw RewarpError.failed("encode") }
    }

    // MARK: PDF and SVG

    private static func pdf(_ src: CGImageSource, mods: Modifiers, output: URL) throws {
        // A multi-page TIFF (a scan) becomes one page per image; any other file gives its main picture.
        let pages = CGImageSourceGetType(src) as String? == "public.tiff" ? Array(0..<CGImageSourceGetCount(src)) : [CGImageSourceGetPrimaryImageIndex(src)]
        let images = pages.compactMap { i in
            CGImageSourceCreateThumbnailAtIndex(src, i, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                        kCGImageSourceThumbnailMaxPixelSize: mods.min ? 2000 : 12_000] as CFDictionary)
        }
        guard images.count == pages.count else { throw RewarpError.unreadable }
        try pdf(images, output: output)
    }

    private static func pdf(_ images: [CGImage], output: URL) throws {
        guard let c = CGContext(output as CFURL, mediaBox: nil, nil) else { throw RewarpError.failed("pdf") }
        for image in images {
            // As JPEG inside, or a photo would make a PDF of 40 MB.
            let flat = flatten(image)
            let data = try encode(flat, props: [:], as: .jpg, quality: 0.88)
            let jpeg = CGDataProvider(data: data as CFData).flatMap { CGImage(jpegDataProviderSource: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) }
            // Long side of an A4 page, so it opens and prints at a sane size.
            let k = 842.0 / Double(max(image.width, image.height))
            var box = CGRect(x: 0, y: 0, width: Double(image.width) * k, height: Double(image.height) * k)
            c.beginPage(mediaBox: &box)
            c.draw(jpeg ?? flat, in: box)
            c.endPage()
        }
        c.closePDF()
    }

    private static func render(svg: URL, lines: Int?) throws -> CGImage {
        guard let image = NSImage(contentsOf: svg), image.size.width > 0, image.size.height > 0 else { throw RewarpError.unreadable }
        let s = image.size
        let k = lines.map { Double($0) / min(s.width, s.height) } ?? max(1, 2048 / max(s.width, s.height))
        guard (s.width * k).isFinite, (s.height * k).isFinite, max(s.width, s.height) * k <= 16_384 else { throw RewarpError.unreadable }     // Int() of more than it holds ends the app
        let w = Int(s.width * k), h = Int(s.height * k)
        guard w > 0, h > 0, w <= 16_384, h <= 16_384,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw RewarpError.unreadable }
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.current = old
        guard let out = c.makeImage() else { throw RewarpError.unreadable }
        return out
    }
}
