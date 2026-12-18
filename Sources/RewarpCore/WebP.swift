import Accelerate
import CWebP
import CoreGraphics
import Foundation
import ImageIO

enum WebP {
    static let longest = 16_383          // the format ends there

    static func encode(_ image: CGImage, props: [CFString: Any], quality: Double) throws -> Data {
        let w = image.width, h = image.height
        // sRGB, because WebP without a colour profile is read as sRGB everywhere.
        guard w <= longest, h <= longest,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = c.data else { throw RewarpError.failed("webp") }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var b = vImage_Buffer(data: pixels, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
        if ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { vImageUnpremultiplyData_RGBA8888(&b, &b, vImage_Flags(kvImageNoFlags)) }
        let facts = [UInt8](exif(props))
        var out: UnsafeMutablePointer<UInt8>?, n = 0
        guard rewarp_webp_encode(pixels.assumingMemoryBound(to: UInt8.self), Int32(w), Int32(h), Int32(w * 4), Float(quality * 100), facts, facts.count, &out, &n) != 0, let out else { throw RewarpError.failed("webp") }
        defer { rewarp_webp_free(out) }
        return Data(bytes: out, count: n)
    }

    /// The EXIF block for these facts, as ImageIO writes it into a JPEG of one pixel.
    private static func exif(_ props: [CFString: Any]) -> Data {
        let data = NSMutableData()
        guard !props.isEmpty, let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let dot = c.makeImage(), let dst = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(dst, dot, props as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { return Data() }
        let b = [UInt8](data as Data), mark = Array("Exif\0\0".utf8)
        var i = 2
        while i + 4 <= b.count, b[i] == 0xFF, b[i + 1] != 0xDA {
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard length >= 2, i + 2 + length <= b.count else { break }
            if b[i + 1] == 0xE1, length >= 8, Array(b[(i + 4)..<(i + 10)]) == mark { return Data(b[(i + 10)..<(i + 2 + length)]) }
            i += 2 + length
        }
        return Data()
    }
}
