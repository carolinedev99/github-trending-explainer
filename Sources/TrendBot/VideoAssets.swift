import Foundation
import AppKit

/// 从 GitHub 抓取 README 里的截图/动图（不下载作者头像，也不用带头像的社交卡片）
struct VideoAssets {
    var readmeImages: [NSImage] = []

    /// readme 由调用方传入（省一次 GitHub API 额度）；为 nil 时没有 README 截图
    static func fetch(_ repo: TrendingRepo, readme: String?) async -> VideoAssets {
        VideoAssets(readmeImages: await readmeImages(repo, readme: readme))
    }

    private static func image(_ urlString: String) async -> NSImage? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(TrendingScraper.userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              data.count < 15_000_000 else { return nil }
        return NSImage(data: data)
    }

    private static func readmeImages(_ repo: TrendingRepo, readme: String?, max: Int = 3) async -> [NSImage] {
        guard let readme else { return [] }
        let pattern = #"!\[[^\]]*\]\(\s*([^)\s]+)|<img[^>]+src=["']([^"']+)["']"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = readme as NSString
        var urls: [String] = []
        for m in re.matches(in: readme, range: NSRange(location: 0, length: ns.length)) {
            for g in 1...2 where m.range(at: g).location != NSNotFound {
                urls.append(ns.substring(with: m.range(at: g)).replacingOccurrences(of: "&amp;", with: "&"))
            }
        }
        let skip = ["shields.io", "badge", "star-history", "trendshift", "contrib.rocks", "visitor", "sponsor",
                    "logo", "icon", "avatar", "emoji", ".svg", "githubusercontent.com/u/", "readme-typing"]
        let candidates = urls.filter { u in !skip.contains { u.lowercased().contains($0) } }
            .map { resolve($0, repo: repo) }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            .prefix(8)

        var out: [NSImage] = []
        for u in candidates {
            guard out.count < max, let img = await image(u),
                  let rep = img.representations.first else { continue }
            let w = rep.pixelsWide, h = rep.pixelsHigh
            // 只要像样的截图：够大、长宽比不离谱
            if w >= 500, h >= 250, Double(w) / Double(h) < 3.2, Double(h) / Double(w) < 2.2 { out.append(img) }
        }
        return out
    }

    private static func resolve(_ u: String, repo: TrendingRepo) -> String {
        if u.hasPrefix("http") {
            // github.com/.../blob/... → raw
            if u.contains("github.com/"), u.contains("/blob/") {
                return u.replacingOccurrences(of: "github.com/", with: "raw.githubusercontent.com/")
                    .replacingOccurrences(of: "/blob/", with: "/")
            }
            return u
        }
        let path = u.hasPrefix("./") ? String(u.dropFirst(2)) : (u.hasPrefix("/") ? String(u.dropFirst()) : u)
        return "https://raw.githubusercontent.com/\(repo.fullName)/HEAD/\(path)"
    }
}
