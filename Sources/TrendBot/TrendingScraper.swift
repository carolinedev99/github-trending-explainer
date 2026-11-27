import Foundation

enum ScrapeError: LocalizedError {
    case http(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .http(let code): return tr("GitHub 返回了 HTTP \(code)，请稍后重试", "GitHub returned HTTP \(code). Please try again later.")
        case .empty: return tr("没有在 GitHub Trending 页面里解析到仓库，页面结构可能变了", "No repositories found on the GitHub Trending page; its layout may have changed.")
        }
    }
}

enum TrendingScraper {
    static let userAgent = "Mozilla/5.0 (Macintosh) TrendBot/1.0"

    /// 默认榜单：只用热榜首页 + 本月活跃搜索，按「今日新增星数」从高到低取前 limit 个。
    /// 注意：GitHub 页面自身的顺序是它的综合热度算法，不是按今日新增排的，所以要整页抓完再排序。
    static func fetch(limit: Int = 10) async throws -> [TrendingRepo] {
        Array(try await fetchPool().filter { !$0.isExtendedPick }.prefix(limit))
    }

    /// 「不看上过榜的」用来补位的分语言热榜
    static let languagePages = ["python", "typescript", "javascript", "go", "rust", "java", "c++", "swift"]

    /// 全部候选，已按今日新增从高到低排好：
    /// 热榜首页 + 本月活跃搜索（默认榜单用），再加分语言热榜 + 本月新项目搜索（只用来补位）
    static func fetchPool() async throws -> [TrendingRepo] {
        var repos = try await trendingPage(nil)
        if repos.isEmpty { throw ScrapeError.empty }
        // 各来源失败或额度用完就跳过
        async let langs = languageTrending()
        async let active = try? searchActiveThisMonth()
        async let fresh = try? searchNewThisMonth()
        let extra = (await active ?? []) + (await langs) + (await fresh ?? [])
        var known = Set(repos.map { $0.fullName.lowercased() })
        for r in extra where known.insert(r.fullName.lowercased()).inserted { repos.append(r) }
        return repos.enumerated().sorted { a, b in
            let x = count(a.element.starsToday), y = count(b.element.starsToday)
            return x != y ? x > y : a.offset < b.offset     // 新增相同时保留原顺序
        }.map(\.element)
    }

    /// 热榜页面：language 为 nil 是全部语言的首页
    private static func trendingPage(_ language: String?) async throws -> [TrendingRepo] {
        let path = language.map { "/" + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0) } ?? ""
        var req = URLRequest(url: URL(string: "https://github.com/trending\(path)?since=daily")!)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en", forHTTPHeaderField: "Accept-Language")
        req.timeoutInterval = 30
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 { throw ScrapeError.http(http.statusCode) }
        return parse(String(decoding: data, as: UTF8.self))
    }

    /// 分语言热榜（网页，不占 API 额度），今日新增是真实数字
    private static func languageTrending() async -> [TrendingRepo] {
        await withTaskGroup(of: [TrendingRepo].self) { group in
            for lang in languagePages {
                group.addTask {
                    ((try? await trendingPage(lang)) ?? [])
                        .filter { !looksSpammy(name: $0.fullName, desc: $0.description, stars: count($0.stars), forks: count($0.forks)) }
                        .map { var r = $0; r.source = "语言热榜"; return r }
                }
            }
            var all: [TrendingRepo] = []
            for await page in group { all += page }
            return all
        }
    }

    // MARK: - 本月活跃的高星项目

    /// 一次搜索最多看多少个候选，每个候选要多花 1 次 API（未登录每小时 60 次，README 也要用）
    static let maxCandidates = 15

    /// 本月新项目：最近 30 天创建、500 星以上的仓库按总星数取前 10，只用来补位（门槛高一些，减少刷星仓库）。
    /// 今日新增按「总星数 ÷ 创建以来天数」估算，不再逐个查动态，整个来源只花 1 次 API
    static func searchNewThisMonth() async throws -> [TrendingRepo] {
        try await search("created:>=\(monthAgo()) stars:>500 fork:false archived:false", source: "新项目", limit: 10,
                         perDayFromAge: true)
    }

    /// 搜索最近 30 天有代码更新（push）的仓库，按总星数从高到低取前若干个，过滤刷星/诈骗，再估算今日新增。
    static func searchActiveThisMonth() async throws -> [TrendingRepo] {
        try await search("pushed:>=\(monthAgo()) stars:>1000 fork:false archived:false", source: "本月活跃", limit: maxCandidates)
    }

    private static func monthAgo() -> String {
        let since = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        day.locale = Locale(identifier: "en_US_POSIX")
        return day.string(from: since)
    }

    private static func search(_ query: String, source: String, limit: Int, perDayFromAge: Bool = false) async throws -> [TrendingRepo] {
        var comps = URLComponents(string: "https://api.github.com/search/repositories")!
        comps.queryItems = [
            .init(name: "q", value: query),
            .init(name: "sort", value: "stars"), .init(name: "order", value: "desc"),
            .init(name: "per_page", value: "60"),
        ]
        let data = try await api(comps.url!)
        struct Resp: Decodable { let items: [Item] }
        struct Item: Decodable {
            let full_name: String; let description: String?; let language: String?
            let stargazers_count: Int; let forks_count: Int
            let created_at: String?
        }
        let items = try JSONDecoder().decode(Resp.self, from: data).items
            .filter { !looksSpammy(name: $0.full_name, desc: $0.description, stars: $0.stargazers_count, forks: $0.forks_count) }
            .prefix(limit)

        func repo(_ i: Item, _ today: Int) -> TrendingRepo {
            TrendingRepo(fullName: i.full_name, description: i.description ?? "", language: i.language,
                         stars: fmt(i.stargazers_count), forks: fmt(i.forks_count),
                         starsToday: fmt(today), source: source, todayEstimated: true)
        }
        if perDayFromAge {
            let iso = ISO8601DateFormatter()
            return items.map { i in
                let created = i.created_at.flatMap { iso.date(from: $0) } ?? Date().addingTimeInterval(-30 * 86400)
                let days = max(Date().timeIntervalSince(created) / 86400, 1)
                return repo(i, Int((Double(i.stargazers_count) / days).rounded()))
            }
        }
        // 并发估算今日新增（一次 4 个）
        var result: [TrendingRepo] = []
        await withTaskGroup(of: TrendingRepo?.self) { group in
            var it = items.makeIterator()
            func add() {
                guard let i = it.next() else { return }
                group.addTask {
                    guard let today = await estimateToday(i.full_name) else { return nil }
                    return repo(i, today)
                }
            }
            for _ in 0..<4 { add() }
            while let r = await group.next() {
                if let r { result.append(r) }
                add()
            }
        }
        return result
    }

    /// 防刷星 / 诈骗仓库：没简介、fork 比例异常高、标题像破解外挂
    static func looksSpammy(name: String, desc: String?, stars: Int, forks: Int) -> Bool {
        let d = (desc ?? "").trimmingCharacters(in: .whitespaces)
        if d.count < 8 { return true }
        if stars > 0, Double(forks) / Double(stars) > 0.6 { return true }
        let text = (name + " " + d).lowercased()
        let bad = ["gta", "crack", "keygen", "cheat", "aimbot", "spoofer", "injector", "executor", "activator",
                   "bypass", "free robux", "robux", "mod menu", "hwid", "unlocker", "sheerid", "破解", "外挂", "激活", "注册机"]
        return bad.contains { text.contains($0) }
    }

    /// 用仓库动态接口（免登录）数最近的加星事件：
    /// 覆盖满 24 小时就直接数；不满 24 小时（太火了，100 条动态只覆盖几小时）就按速度折算到 24 小时。
    static func estimateToday(_ fullName: String) async -> Int? {
        guard let url = URL(string: "https://api.github.com/repos/\(fullName)/events?per_page=100"),
              let data = try? await api(url) else { return nil }
        struct Ev: Decodable { let type: String; let created_at: Date }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let events = try? dec.decode([Ev].self, from: data) else { return nil }
        // 接口返回的顺序并不严格按时间，也可能少于 100 条，所以只看加星事件自身的时间
        let now = Date()
        let dayAgo = now.addingTimeInterval(-86400)
        let stars = events.filter { $0.type == "WatchEvent" }.map(\.created_at)
        guard let oldestStar = stars.min() else { return 0 }
        // 最近 100 条动态已覆盖满 24 小时：直接数（不太火的项目）
        if oldestStar <= dayAgo || events.count < 90 {
            return stars.filter { $0 > dayAgo }.count
        }
        // 太火了，100 条动态只覆盖几个小时：按「最早一颗星 → 现在」的速度折算成 24 小时
        let span = max(now.timeIntervalSince(oldestStar), 1800)
        return Int((Double(stars.count) / span * 86400).rounded())
    }

    private static func api(_ url: URL) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 { throw ScrapeError.http(http.statusCode) }
        return data
    }

    static func fmt(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// "1,652" → 1652；解析不了的排最后
    static func count(_ s: String) -> Int { Int(s.replacingOccurrences(of: ",", with: "")) ?? -1 }

    static func parse(_ html: String) -> [TrendingRepo] {
        let articles = html.components(separatedBy: "<article class=\"Box-row\">").dropFirst()
        return articles.compactMap { block -> TrendingRepo? in
            let chunk = block.components(separatedBy: "</article>").first ?? block
            guard let path = match(#"<h2[^>]*>\s*<a[^>]*href="/([^"/]+/[^"/]+)""#, chunk) else { return nil }
            let desc = match(#"<p class="col-9[^"]*">([\s\S]*?)</p>"#, chunk).map(cleanText) ?? ""
            let lang = match(#"itemprop="programmingLanguage">([^<]+)<"#, chunk).map(cleanText)
            let stars = match(#"href="/[^"]+/stargazers"[^>]*>[\s\S]*?</svg>\s*([\d,]+)"#, chunk) ?? "?"
            let forks = match(#"href="/[^"]+/forks"[^>]*>[\s\S]*?</svg>\s*([\d,]+)"#, chunk) ?? "?"
            let today = match(#"([\d,]+)\s+stars? today"#, chunk) ?? "?"
            return TrendingRepo(fullName: path, description: desc, language: lang,
                                stars: stars, forks: forks, starsToday: today)
        }
    }

    /// 通过 GitHub API 取 README 原文（未登录每小时 60 次，够用）
    static func fetchReadme(_ fullName: String, maxChars: Int = 12000) async -> String? {
        guard let url = URL(string: "https://api.github.com/repos/\(fullName)/readme") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github.raw", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 30
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return text.count > maxChars ? String(text.prefix(maxChars)) + "\n…（README 已截断）" : text
    }

    // MARK: - helpers

    private static func match(_ pattern: String, _ s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    private static func cleanText(_ s: String) -> String {
        let noTags = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return decodeEntities(noTags)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ s: String) -> String {
        var out = s
        for (k, v) in ["&quot;": "\"", "&#39;": "'", "&#x27;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "] {
            out = out.replacingOccurrences(of: k, with: v)
        }
        if let re = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = out as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let isHex = ns.substring(with: m.range(at: 1)) == "x"
                let num = ns.substring(with: m.range(at: 2))
                if let code = UInt32(num, radix: isHex ? 16 : 10), let scalar = Unicode.Scalar(code) {
                    result.append(Character(scalar))
                } else {
                    result += ns.substring(with: m.range)
                }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            out = result
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }
}
