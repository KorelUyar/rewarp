import Foundation
import Testing
@testable import RewarpCore

@Suite struct NameTests {
    @Test(arguments: [
        ("clip+5mb.mp4", "clip.mp4"), ("clip.mp4+5mb", "clip.mp4"), ("clip.mp4+1.5mb", "clip.mp4"), ("clip+1.5mb.mp4", "clip.mp4"),
        ("a+min+1080p.mov", "a.mov"), ("IMG 1+NoBG.PNG", "IMG 1.PNG"), ("v1.2 final+min.jpg", "v1.2 final.jpg"),
        ("me+you.jpg", "me+you.jpg"), ("me+you+min.jpg", "me+you.jpg"), ("C++.pdf", "C++.pdf"), ("+min.jpg.png", "+min.jpg.png"),
    ]) func clean(_ name: String, _ want: String) { #expect(ParsedName(name)?.cleanName == want) }

    @Test(arguments: [".jpg", "photo", ".hidden.jpg", "+min.jpg", "photo.", "a.b c", "photo.jp/g"])
    func refused(_ name: String) { #expect(ParsedName(name) == nil) }

    @Test func values() {
        #expect(ParsedName("a+5mb.mp4")?.modifiers.maxBytes == 5_000_000)
        #expect(ParsedName("a+800kb.jpg")?.modifiers.maxBytes == 800_000)
        #expect(ParsedName("a+4k.mp4")?.modifiers.lines == 2160)
        #expect(ParsedName("a+0mb.mp4")?.modifiers.isEmpty == true)
        #expect(ParsedName("a+99999p.mp4")?.modifiers.isEmpty == true)
        #expect(ParsedName("a+1.2.3mb.mp4")?.modifiers.isEmpty == true)
    }
}
