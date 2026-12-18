import AVFoundation
import Foundation
import ImageIO
import Testing
@testable import RewarpCore

@Suite(.serialized) struct EngineTests {
    // MARK: the promise: nothing is ever lost

    @Test func convertAndRenameBack() async throws {
        let d = try Desk(); try d.heic("a.heic"); let was = d.data("a.heic")
        let r = try #require(try await d.rename("a.heic", "a.jpg")?.record)
        #expect(Sniffer.format(of: d["a.jpg"]) == .jpg)
        #expect(r.before == Int64(was!.count) && r.after == Int64(d.size("a.jpg")))
        #expect(d.names == ["a.jpg"])
        #expect(try await d.rename("a.jpg", "a.heic") == .restored)
        #expect(d.data("a.heic") == was)
        #expect(d.names == ["a.heic"])
    }

    @Test func undoFromTheApp() async throws {
        let d = try Desk(); try d.heic("a.heic"); let was = d.data("a.heic")
        let r = try #require(try await d.rename("a.heic", "a+min.jpg")?.record)
        #expect(d.names == ["a.jpg"])
        try await d.engine.undo(r.id)
        #expect(d.names == ["a.heic"] && d.data("a.heic") == was)
        await #expect(throws: RewarpError.originalGone) { try await d.engine.undo(r.id) }
    }

    @Test func undoSameName() async throws {
        let d = try Desk(); try d.photo("a.jpg"); let was = d.data("a.jpg")
        let r = try #require(try await d.rename("a.jpg", "a+min.jpg")?.record)
        #expect(d.names == ["a.jpg"] && d.size("a.jpg") < was!.count)
        try await d.engine.undo(r.id)
        #expect(d.names == ["a.jpg"] && d.data("a.jpg") == was)
    }

    @Test func undoKeepsAnEditedResult() async throws {
        let d = try Desk(); try d.heic("a.heic"); let was = d.data("a.heic")
        let r = try #require(try await d.rename("a.heic", "a.jpg")?.record)
        try d.photo("a.jpg", "300x200"); let edited = d.data("a.jpg")
        try await d.engine.undo(r.id)
        #expect(d.data("a.heic") == was && d.data("a.jpg") == edited)
    }

    @Test func undoNeverReplacesAStranger() async throws {
        let d = try Desk(); try d.heic("a.heic"); let was = d.data("a.heic")
        let r = try #require(try await d.rename("a.heic", "a.jpg")?.record)
        try Data("mine".utf8).write(to: d["a.heic"])
        let to = try await d.engine.undo(r.id)
        #expect(to.lastPathComponent == "a 2.heic" && d.data("a 2.heic") == was && d.data("a.heic") == Data("mine".utf8))
    }

    @Test func resultNeverReplacesAStranger() async throws {
        let d = try Desk(); try d.heic("a.heic"); try Data("mine".utf8).write(to: d["a.jpg"])
        let r = try #require(try await d.rename("a.heic", "a+min.jpg")?.record)
        #expect(r.output.lastPathComponent == "a 2.jpg" && d.data("a.jpg") == Data("mine".utf8))
        #expect(d.names == ["a 2.jpg", "a.jpg"])
    }

    @Test func damagedFileStaysAsItIs() async throws {
        let d = try Desk(); try d.heic("a.heic")
        let bad = d.data("a.heic")!.prefix(3_000); try Data(bad).write(to: d["a.heic"])
        #expect(try await d.rename("a.heic", "a.jpg")?.error != nil)
        #expect(d.data("a.jpg") == Data(bad))
        #expect(await d.engine.history.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.store.path).isEmpty)
    }

    @Test(arguments: ["jpg", "png", "mp4", "mov"]) func halfAFile(_ ext: String) async throws {
        let d = try Desk()
        if ext == "jpg" || ext == "png" { try d.photo("a.\(ext)") } else { try d.clip("a.\(ext)", 3) }
        let all = d.data("a.\(ext)")!, half = Data(all.prefix(all.count * 2 / 3)); try half.write(to: d["a.\(ext)"])
        let to = ["jpg": "heic", "png": "jpg", "mp4": "mov", "mov": "mp4"][ext]!
        #expect(try await d.rename("a.\(ext)", "a.\(to)")?.error == .unreadable)
        #expect(d.data("a.\(to)") == half)
    }

    @Test func changedWhileConverting() async throws {
        let d = try Desk(); try d.clip("a.mp4", 12)
        try FileManager.default.moveItem(at: d["a.mp4"], to: d["a+min.mp4"])
        await d.engine.renamed(d["a.mp4"], to: d["a+min.mp4"])
        while !d.jobs.contains(where: { if case .converting = $0.state { return true }; return false }) { try await Task.sleep(for: .milliseconds(10)) }
        let h = try FileHandle(forWritingTo: d["a+min.mp4"]); try h.seekToEnd(); try h.write(contentsOf: Data([1, 2, 3])); try h.close()
        let now = d.data("a+min.mp4")
        await d.engine.idle()
        #expect(d.last == .failed(.changedMeanwhile))
        #expect(d.names == ["a+min.mp4"] && d.data("a+min.mp4") == now)
    }

    @Test func cancel() async throws {
        let d = try Desk(); try d.clip("a.mp4", 20); let was = d.data("a.mp4")
        try FileManager.default.moveItem(at: d["a.mp4"], to: d["a+min.mp4"])
        let id = try #require(await d.engine.renamed(d["a.mp4"], to: d["a+min.mp4"]))
        while !d.jobs.contains(where: { if case .converting = $0.state { return true }; return false }) { try await Task.sleep(for: .milliseconds(10)) }
        await d.engine.cancel(id); await d.engine.idle()
        #expect(d.last == .cancelled && d.data("a+min.mp4") == was)
    }

    @Test func waitsForAFileStillBeingWritten() async throws {
        let d = try Desk(); try d.photo("src.png"); let all = d.data("src.png")!
        try Data(all.prefix(all.count / 2)).write(to: d["a.jpg"])
        let h = try FileHandle(forWritingTo: d["a.jpg"]); try h.seekToEnd()
        await d.engine.renamed(d["a.png"], to: d["a.jpg"])
        for i in 0..<5 { try await Task.sleep(for: .milliseconds(120)); let n = all.count / 2, s = n + (all.count - n) * i / 5, e = n + (all.count - n) * (i + 1) / 5; try h.write(contentsOf: all[s..<e]) }
        try h.close(); await d.engine.idle()
        #expect(d.last?.record?.before == Int64(all.count))
    }

    @Test func keepsTagsAndCreationDate() async throws {
        let d = try Desk(); try d.heic("a.heic")
        let born = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.creationDate: born, .posixPermissions: 0o640], ofItemAtPath: d["a.heic"].path)
        try d.sh("/usr/bin/xattr", ["-w", "com.apple.metadata:_kMDItemUserTags", "red", d["a.heic"].path])
        try d.sh("/usr/bin/xattr", ["-w", "com.apple.quarantine", "0081;0;Test;", d["a.heic"].path])
        try await d.rename("a.heic", "a.jpg")
        let a = try FileManager.default.attributesOfItem(atPath: d["a.jpg"].path)
        #expect(a[.creationDate] as? Date == born && a[.posixPermissions] as? Int == 0o640)
        try d.sh("/usr/bin/xattr", ["-p", "com.apple.metadata:_kMDItemUserTags", d["a.jpg"].path])
        try d.sh("/usr/bin/xattr", ["-p", "com.apple.quarantine", d["a.jpg"].path])
    }

    @Test func secondConversionStartsFromTheOriginal() async throws {
        let d = try Desk(); try d.heic("a.heic")
        let direct = try Desk(); try FileManager.default.copyItem(at: d["a.heic"], to: direct["a.heic"])
        try await direct.rename("a.heic", "a.png")
        try await d.rename("a.heic", "a.jpg")
        try await d.rename("a.jpg", "a.png")
        #expect(d.data("a.png") == direct.data("a.png"))
    }

    @Test func historySurvivesARestart() async throws {
        let d = try Desk(); try d.heic("a.heic"); let was = d.data("a.heic")
        let r = try #require(try await d.rename("a.heic", "a.jpg")?.record)
        let again = try Engine(store: d.store) { _ in }
        #expect(await again.history == [r])
        try await again.undo(r.id)
        #expect(d.data("a.heic") == was)
    }

    // MARK: when it must do nothing

    @Test func ignores() async throws {
        let d = try Desk(); try d.photo("a.jpg"); try d.photo("b.png"); try Data("x = 1".utf8).write(to: d["c.txt"])
        #expect(try await d.rename("a.jpg", "a.jpeg") == nil)          // same format
        #expect(try await d.rename("a.jpeg", "holiday.jpeg") == nil)   // just a name
        #expect(try await d.rename("b.png", "b.zip") == nil)           // not ours
        #expect(try await d.rename("c.txt", "c.html") == nil)          // somebody's source code
        #expect(try await d.rename("b.zip", "b.crdownload") == nil)
        #expect(try await d.rename("b.crdownload", "b.jpg") == nil)    // a browser finishing a download
        #expect(d.jobs.isEmpty)
    }

    @Test func leavesRepositoriesAlone() async throws {
        let d = try Desk(); try FileManager.default.createDirectory(at: d[".git"], withIntermediateDirectories: true)
        try d.photo("a.png")
        #expect(try await d.rename("a.png", "a.jpg") == nil)
    }

    @Test func impossibleLeavesTheFile() async throws {
        let d = try Desk(); try d.photo("a.png"); let was = d.data("a.png")
        #expect(try await d.rename("a.png", "a.docx")?.error == .unsupported(from: .png, to: .docx))
        #expect(d.data("a.docx") == was)
        #expect(try await d.rename("a.docx", "a.png") == nil)          // and back again without a word
    }
}

@Suite(.serialized) struct FormatTests {
    @Test(arguments: ["jpg", "heic", "avif", "tiff", "gif", "bmp", "jp2", "webp", "pdf", "ico", "icns"])
    func picture(_ ext: String) async throws {
        let d = try Desk(); try d.photo("a.png")
        #expect(try await d.rename("a.png", "a.\(ext)")?.record != nil)
        #expect(Sniffer.format(of: d["a.\(ext)"]) ?? .tiff == Format(ext: ext))
    }

    @Test func readsWebp() async throws {
        let d = try Desk(); try d.photo("t.png"); try d.sh("/opt/homebrew/bin/cwebp", ["-quiet", d["t.png"].path, "-o", d["a.webp"].path])
        #expect(try await d.rename("a.webp", "a.jpg")?.record != nil)
    }

    @Test(arguments: [("a+200kb.jpg", 200_000), ("a+300kb.heic", 300_000), ("a+400kb.png", 400_000), ("a+150kb.webp", 150_000)])
    func pictureLimit(_ name: String, _ limit: Int) async throws {
        let d = try Desk(); try d.photo("a.bmp", "3000x2000")
        let r = try #require(try await d.rename("a.bmp", name)?.record)
        #expect(r.after <= limit && Double(r.after) > Double(limit) * 0.5)
    }

    @Test func minPngThatCantShrink() async throws {
        let d = try Desk(); try d.photo("a.png", "1200x800")
        #expect(try await d.rename("a.png", "a+min.png")?.error == .noSmaller)
        try d.photo("b.png", "4000x3000")
        #expect(try await d.rename("b.png", "b+min.png")?.record != nil)
        #expect(try d.probe("b.png", "stream=width") == "2560")
    }

    @Test func pictureLines() async throws {
        let d = try Desk(); try d.photo("a.png", "3000x2000")
        try await d.rename("a.png", "a+1080p.jpg")
        #expect(try d.probe("a.jpg", "stream=width,height") == "1620,1080")
    }

    @Test func noMetadata() async throws {
        let d = try Desk(); try d.photo("a.jpg")
        let src = CGImageSourceCreateWithURL(d["a.jpg"] as CFURL, nil)!
        let dst = CGImageDestinationCreateWithURL(d["g.jpg"] as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImageFromSource(dst, src, 0, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 47.0, kCGImagePropertyGPSLatitudeRef: "N"], kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "secret"]] as CFDictionary)
        #expect(CGImageDestinationFinalize(dst))
        func props(_ n: String) -> [CFString: Any] { CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(d[n] as CFURL, nil)!, 0, nil) as! [CFString: Any] }
        #expect(props("g.jpg")[kCGImagePropertyGPSDictionary] != nil)
        try FileManager.default.copyItem(at: d["g.jpg"], to: d["k.jpg"])
        try await d.rename("k.jpg", "k.heic")
        #expect(props("k.heic")[kCGImagePropertyGPSDictionary] != nil)
        let before = d.size("g.jpg")
        try await d.rename("g.jpg", "g+nometa.jpg")
        #expect(props("g.jpg")[kCGImagePropertyGPSDictionary] == nil)
        #expect(d.size("g.jpg") <= before)             // not compressed again
        // A phone photo held upright stays upright.
        let r = CGImageDestinationCreateWithURL(d["r.jpg"] as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImageFromSource(r, src, 0, [kCGImagePropertyOrientation: 6, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 47.0]] as CFDictionary)
        #expect(CGImageDestinationFinalize(r))
        try await d.rename("r.jpg", "r+nometa.jpg")
        #expect(props("r.jpg")[kCGImagePropertyOrientation] as? Int == 6)
        #expect(props("r.jpg")[kCGImagePropertyGPSDictionary] == nil)
        #expect(!String(decoding: d.data("g.jpg")!, as: UTF8.self).contains("secret"))
    }

    // MARK: video and sound

    @Test func movToMp4LosesNothing() async throws {
        let d = try Desk(); try d.clip("a.mov")
        try d.ffmpeg("-i \(d["a.mov"].path) -map 0:v -c copy -bsf:v h264_mp4toannexb -f h264", "before.h264")
        #expect(try await d.rename("a.mov", "a.mp4")?.record?.repackaged == true)
        #expect(Sniffer.format(of: d["a.mp4"]) == .mp4)
        try d.ffmpeg("-i \(d["a.mp4"].path) -map 0:v -c copy -bsf:v h264_mp4toannexb -f h264", "after.h264")
        #expect(d.data("before.h264") == d.data("after.h264"))          // the very same video stream
    }

    @Test func proresBecomesPlayable() async throws {
        let d = try Desk(); try d.clip("a.mov", 2, codec: "-c:v prores_ks")
        #expect(try await d.rename("a.mov", "a.mp4")?.record != nil)
        #expect(try d.probe("a.mp4", "stream=codec_name") == "h264")
    }

    @Test(arguments: [2, 5])
    func videoLimit(_ mb: Int) async throws {
        let d = try Desk(); try d.ffmpeg("-f lavfi -i mandelbrot=s=1920x1080:r=30 -f lavfi -i sine=d=15 -t 15 -c:v libx264 -preset ultrafast -crf 14 -pix_fmt yuv420p -c:a aac", "a.mp4")
        let before = d.size("a.mp4")
        let r = try #require(try await d.rename("a.mp4", "a+\(mb)mb.mp4")?.record)
        print("video \(before) -> \(r.after)", try d.probe("a.mp4", "stream=width,height"))
        #expect(r.after <= mb * 1_000_000 && r.after > mb * 500_000)
        #expect(abs((Double(try d.probe("a.mp4", "format=duration")) ?? 0) - 15) < 0.2)
    }

    @Test func videoLines() async throws {
        let d = try Desk(); try d.clip("a.mov")
        try await d.rename("a.mov", "a+720p.mp4")
        #expect(try d.probe("a.mp4", "stream=width,height") == "1280,720")
        #expect(try d.probe("a.mp4", "stream=codec_name", "a:0") == "aac")
    }

    @Test(arguments: ["m4a", "wav", "aiff", "flac", "caf"])
    func soundOfAVideo(_ ext: String) async throws {
        let d = try Desk(); try d.clip("a.mp4", 3)
        #expect(try await d.rename("a.mp4", "a.\(ext)")?.record != nil)
        #expect(abs((Double(try d.probe("a.\(ext)", "format=duration", "a:0")) ?? 0) - 3) < 0.1)
        #expect(try d.probe("a.\(ext)", "stream=sample_rate,channels", "a:0") == "44100,2")
    }

    @Test(arguments: ["mp3", "flac", "ogg"])
    func reads(_ ext: String) async throws {
        let d = try Desk(); try d.ffmpeg("-f lavfi -i sine=f=440:d=3 -ac 2 -metadata title=Tone", "a.\(ext)")
        #expect(try await d.rename("a.\(ext)", "a.m4a")?.record != nil)
        #expect(abs((Double(try d.probe("a.m4a", "format=duration", "a:0")) ?? 0) - 3) < 0.1)
    }

    /// Voice memos and synthetic speech: low sample rates, one channel.
    @Test(arguments: [8_000, 11_025, 16_000, 22_050, 32_000, 37_800, 96_000]) func sampleRates(_ hz: Int) async throws {
        let d = try Desk()
        for ch in [1, 2] {
            try d.ffmpeg("-f lavfi -i sine=f=440:d=3:r=\(hz) -ac \(ch)", "a.wav")
            #expect(try await d.rename("a.wav", "a.m4a")?.record != nil)
            #expect(abs(try await AVURLAsset(url: d["a.m4a"]).load(.duration).seconds - 3) < 0.05)      // without the encoder's lead-in
            try FileManager.default.removeItem(at: d["a.m4a"])
        }
        try d.ffmpeg("-f lavfi -i testsrc2=s=640x360:r=30:d=3 -f lavfi -i sine=f=440:d=3:r=\(hz) -c:v libx264 -pix_fmt yuv420p -c:a pcm_s16le -ac 1", "v.mov")
        #expect(try await d.rename("v.mov", "v+1mb.mp4")?.record != nil)
        #expect(try d.probe("v.mp4", "stream=codec_name", "a:0") == "aac")
    }

    @Test(arguments: [(8_000, 1), (22_050, 1), (44_100, 2), (48_000, 2), (96_000, 2)]) func mp3(_ hz: Int, _ ch: Int) async throws {
        let d = try Desk()
        try d.ffmpeg("-f lavfi -i sine=f=440:d=5:r=\(hz) -ac \(ch) -metadata title=Grüezi -metadata artist=-b", "a.m4a")
        #expect(try await d.rename("a.m4a", "a.mp3")?.record != nil)
        #expect(try d.probe("a.mp3", "stream=codec_name,channels", "a:0") == "mp3,\(ch)")
        #expect(abs(try await AVURLAsset(url: d["a.mp3"]).load(.duration).seconds - 5) < 0.1)
        #expect(try d.probe("a.mp3", "format_tags=title,artist", "a:0") == "Grüezi,-b")
    }

    @Test func oldVideo() async throws {
        let d = try Desk()
        let src = "-f lavfi -i testsrc2=s=640x360:d=2:r=25 -f lavfi -i sine=d=2"
        try d.ffmpeg(src + " -c:v mpeg2video -c:a mp2", "a.mpg")
        #expect(try await d.rename("a.mpg", "a.mp4")?.record != nil)
        #expect(try d.probe("a.mp4", "stream=codec_name") == "h264")
        try d.ffmpeg(src + " -c:v mjpeg -c:a pcm_s16le", "b.avi")
        #expect(try await d.rename("b.avi", "b.mp4")?.record != nil)
        try d.ffmpeg(src + " -c:v mpeg4 -vtag XVID -c:a libmp3lame", "c.avi")
        #expect(try await d.rename("c.avi", "c.mp4")?.error == .unknownCodec)
        try d.ffmpeg(src + " -c:v mjpeg -c:a pcm_s16le", "d.avi")
        let h = try FileHandle(forWritingTo: d["d.avi"]); try h.truncate(atOffset: UInt64(d.size("d.avi") / 2)); try h.close()
        #expect(try await d.rename("d.avi", "d.mp4")?.error == .unreadable)
    }

    @Test func swapNeverLosesAnEdit() throws {
        let d = try Desk()
        try Data("converted".utf8).write(to: d["f.txt"]); try Data("original".utf8).write(to: d["copy"])
        let stamp = Files.Stamp(d["f.txt"])!
        try Data("edited just now".utf8).write(to: d["f.txt"])
        #expect(throws: RewarpError.changedMeanwhile) { try Files.swap(d["copy"], into: d["f.txt"], expecting: stamp) }
        #expect(try String(contentsOf: d["f.txt"], encoding: .utf8) == "edited just now")
        try Files.swap(d["copy"], into: d["f.txt"], expecting: Files.Stamp(d["f.txt"])!)
        #expect(try String(contentsOf: d["f.txt"], encoding: .utf8) == "original")
    }

    @Test(arguments: ["1e300", "99999999", "nan"]) func absurdPicture(_ n: String) async throws {
        let d = try Desk()
        try Data("<svg xmlns='http://www.w3.org/2000/svg' width='\(n)' height='\(n)' viewBox='0 0 9 9'><rect width='9' height='9'/></svg>".utf8).write(to: d["a.svg"])
        _ = try await d.rename("a.svg", "a.png")          // refused or drawn, but the app lives
        #expect(d.size("a.png") > 0)
    }

    @Test func mp3Limits() async throws {
        let d = try Desk(); try d.clip("a.mov", 20)
        #expect(try await d.rename("a.mov", "a+300kb.mp3")?.record != nil)
        #expect(d.size("a.mp3") <= 300_000 && d.size("a.mp3") > 200_000)
        try d.clip("b.mov", 20)
        #expect(try await d.rename("b.mov", "b+5kb.mp3")?.error == .tooSmallTarget)
    }

    @Test func webpKeepsTransparencyAndFacts() async throws {
        let d = try Desk()
        try d.ffmpeg("-f lavfi -i color=c=red@0.5:s=64x64,format=rgba -frames:v 1 -update 1", "t.png")
        #expect(try await d.rename("t.png", "t.webp")?.record != nil)
        let c = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(d["t.webp"] as CFURL, nil)!, 0, nil)!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let p = c.data!.assumingMemoryBound(to: UInt8.self)
        #expect(abs(Int(p[3]) - 127) < 4 && abs(Int(p[0]) - 127) < 8 && p[1] < 8)
        try d.photo("a.jpg")
        let dst = CGImageDestinationCreateWithURL(d["g.jpg"] as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImageFromSource(dst, CGImageSourceCreateWithURL(d["a.jpg"] as CFURL, nil)!, 0, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 47.0, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
        #expect(CGImageDestinationFinalize(dst))
        func gps(_ n: String) -> Any? { (CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(d[n] as CFURL, nil)!, 0, nil) as! [CFString: Any])[kCGImagePropertyGPSDictionary] }
        try FileManager.default.copyItem(at: d["g.jpg"], to: d["n.jpg"])
        try await d.rename("g.jpg", "g.webp"); #expect(gps("g.webp") != nil)
        try await d.rename("n.jpg", "n+nometa.webp"); #expect(gps("n.webp") == nil)
    }

    @Test func gifBothWays() async throws {
        let d = try Desk(); try d.clip("a.mp4", 2)
        #expect(try await d.rename("a.mp4", "a.gif")?.record != nil)
        try FileManager.default.copyItem(at: d["a.gif"], to: d["b.gif"])
        #expect(try await d.rename("b.gif", "b.mp4")?.record != nil)
        #expect(abs((Double(try d.probe("b.mp4", "format=duration")) ?? 0) - 2) < 0.2)
    }

    @Test func silentVideoHasNoSound() async throws {
        let d = try Desk(); try d.ffmpeg("-f lavfi -i testsrc2=d=1 -c:v libx264 -pix_fmt yuv420p", "a.mp4")
        #expect(try await d.rename("a.mp4", "a.m4a")?.error == .noAudio)
    }

    // MARK: documents

    @Test(arguments: ["docx", "pdf", "html", "txt", "odt", "doc"])
    func document(_ ext: String) async throws {
        let d = try Desk(); try Data(#"{\rtf1\ansi Hello \b Rewarp\b0 , gr\'fcezi.}"#.utf8).write(to: d["a.rtf"])
        #expect(try await d.rename("a.rtf", "a.\(ext)")?.record != nil)
        try FileManager.default.moveItem(at: d["a.\(ext)"], to: d["b.\(ext)"])
        if ext != "txt" { #expect(try await d.rename("b.\(ext)", "b.txt")?.record != nil || ext == "html") }
        if ext != "html" { #expect(String(decoding: d.data("b.txt") ?? Data(), as: UTF8.self).contains("grüezi")) }
    }

    @Test func pagesOfAPDF() async throws {
        let d = try Desk(); try Data(String(repeating: "Line of text\n", count: 200).utf8).write(to: d["a.txt"])
        try await d.rename("a.txt", "a.pdf")
        let r = try #require(try await d.rename("a.pdf", "a.png")?.record)
        #expect(d.names == ["a pages", "a.png"])
        try await d.engine.undo(r.id)
        #expect(d.names == ["a.pdf"])
    }

    @Test func readsAScan() async throws {
        let d = try Desk(); try Data("Invoice number 4711".utf8).write(to: d["a.txt"])
        try await d.rename("a.txt", "a.pdf"); try FileManager.default.moveItem(at: d["a.pdf"], to: d["b.pdf"])
        try await d.rename("b.pdf", "b.png"); try FileManager.default.moveItem(at: d["b.png"], to: d["c.png"])
        try await d.rename("c.png", "c.pdf"); try FileManager.default.moveItem(at: d["c.pdf"], to: d["e.pdf"])
        #expect(try await d.rename("e.pdf", "e.txt")?.record != nil)
        #expect(String(decoding: d.data("e.txt") ?? Data(), as: UTF8.self).contains("4711"))
    }
}

/// The whole way: a real rename on disk, seen through FSEvents.
@Suite(.serialized) struct WatcherTests {
    @Test func seesRenames() async throws {
        let d = try Desk()
        let e = d.engine!
        let w = RenameWatcher { old, new in Task { await e.renamed(old, to: new) } }
        w.start([d.dir]); defer { w.stop() }
        try await Task.sleep(for: .milliseconds(300))
        try d.heic("a.heic"); let was = d.data("a.heic")
        try await Task.sleep(for: .milliseconds(300))
        // mv, not our own process: our own events are ignored on purpose.
        try d.sh("/bin/mv", [d["a.heic"].path, d["a.jpg"].path])
        try await until { d.last?.record != nil }
        #expect(Sniffer.format(of: d["a.jpg"]) == .jpg)
        try d.sh("/bin/mv", [d["a.jpg"].path, d["a.heic"].path])
        try await until { d.last == .restored }
        #expect(d.data("a.heic") == was)
    }

    private func until(_ ok: () -> Bool) async throws {
        for _ in 0..<200 { if ok() { return }; try await Task.sleep(for: .milliseconds(50)) }
        Issue.record("timed out")
    }
}

@Suite struct MigrationTests {
    @Test func originalsOfTheEarlierAppComeBack() async throws {
        let d = try Desk(); try d.heic("a.heic"); let was = d.data("a.heic")
        let r = try #require(try await d.rename("a.heic", "a.jpg")?.record)
        let base = d.dir.deletingLastPathComponent(), new = base.appendingPathComponent("new/Originals")
        #expect(Migration.moveOriginals(from: d.store, to: new) == 1)
        #expect(!Files.exists(d.store))
        #expect(Migration.moveOriginals(from: d.store, to: new) == 0)
        let e = try Engine(store: new) { _ in }
        try await e.undo(r.id)
        #expect(d.data("a.heic") == was)
    }

    @Test func nothingIsReplaced() throws {
        let d = try Desk(), id = UUID().uuidString, fm = FileManager.default
        let new = d.dir.appendingPathComponent("new")
        for (root, text) in [(d.store, "old"), (new, "new")] {
            try fm.createDirectory(at: root.appendingPathComponent(id), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: root.appendingPathComponent("\(id)/original"))
        }
        #expect(Migration.moveOriginals(from: d.store, to: new) == 0)
        #expect(try String(contentsOf: new.appendingPathComponent("\(id)/original"), encoding: .utf8) == "new")
        #expect(try String(contentsOf: d.store.appendingPathComponent("\(id)/original"), encoding: .utf8) == "old")
    }
}
