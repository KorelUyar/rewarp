import Foundation
import Testing
@testable import RewarpCore

@Suite struct ReleaseTests {
    private func json(_ tag: String, _ name: String, _ url: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["tag_name": tag, "assets": [["name": name, "browser_download_url": url]]])
    }

    @Test func versions() {
        #expect(Release.isNewer("0.10", than: "0.9"))
        #expect(Release.isNewer("1.0.1", than: "1.0"))
        #expect(!Release.isNewer("1.2.0", than: "1.2"))
        #expect(!Release.isNewer("0.9.9", than: "1.0"))
        #expect(!Release.isNewer("garbage", than: "0.1"))
    }

    @Test func onlyTheRightFileFromTheRightPlace() {
        let good = "https://github.com/o/r/releases/download/v0.2.0/Rewarp.zip"
        #expect(Release(github: json("v0.2.0", "Rewarp.zip", good), repo: "o/r", asset: "Rewarp.zip")?.version == "0.2.0")
        for bad in ["http://github.com/o/r/releases/download/v1/Rewarp.zip", "https://github.com.evil.example/o/r/releases/download/v1/Rewarp.zip",
                    "https://github.com/x/r/releases/download/v1/Rewarp.zip", "https://github.com/o/r/releases/download/../../../x/Rewarp.zip"] {
            #expect(Release(github: json("v9", "Rewarp.zip", bad), repo: "o/r", asset: "Rewarp.zip") == nil)
        }
        #expect(Release(github: json("v9", "Other.zip", good), repo: "o/r", asset: "Rewarp.zip") == nil)
        #expect(Release(github: Data("no".utf8), repo: "o/r", asset: "Rewarp.zip") == nil)
    }
}
