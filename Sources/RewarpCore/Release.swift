import Foundation

/// A published version, as GitHub describes it. Pure parsing, so all of it is tested.
public struct Release: Equatable, Sendable {
    public let version: String
    public let zip: URL

    /// Only a zip with the expected name from the expected repository counts.
    public init?(github data: Data, repo: String, asset: String) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = json["tag_name"] as? String,
              let assets = json["assets"] as? [[String: Any]],
              let link = assets.first(where: { $0["name"] as? String == asset })?["browser_download_url"] as? String,
              let url = URL(string: link), url.scheme == "https", url.host == "github.com",
              url.path.hasPrefix("/\(repo)/releases/download/"), !url.path.contains("..") else { return nil }
        version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        zip = url
    }

    /// "0.10" is newer than "0.9"; "1.2.0" and "1.2" are the same.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
