import Foundation

struct TrendingRepo: Codable, Hashable {
    var fullName: String
    var description: String
    var language: String?
    var stars: String
    var forks: String
    var starsToday: String
    /// 来源：nil/"热榜" = GitHub Trending 首页；"本月活跃" = 最近一个月有更新的高星仓库搜索；
    /// "语言热榜" = 分语言 Trending 页；"新项目" = 最近一个月创建的仓库搜索
    var source: String? = nil
    /// 今日新增是否为估算值（搜索来的项目按最近加星速度推算）
    var todayEstimated: Bool? = nil

    var todayLabelZh: String { (todayEstimated == true ? "约 " : "") + "+" + starsToday }
    var todayLabel: String { Lang.isEN ? (todayEstimated == true ? "~ " : "") + "+" + starsToday : todayLabelZh }
    var isSearchPick: Bool { source != nil && source != "热榜" }
    /// 只用来给「不看上过榜的」补位的来源，不进默认 Top 10
    var isExtendedPick: Bool { source == "语言热榜" || source == "新项目" }
    /// 创建不到 30 天的新仓库：容易被刷星或伪装，详情页提示用户自行核实
    var isNewRepo: Bool { source == "新项目" }
    var sourceLabelZh: String {
        switch source {
        case "新项目": return "本月新项目"
        case "语言热榜": return (language ?? "") + " 热榜"
        default: return "本月活跃"
        }
    }
    var sourceLabel: String {
        guard Lang.isEN else { return sourceLabelZh }
        switch source {
        case "新项目": return "New this month"
        case "语言热榜": return (language ?? "Language") + " trending"
        default: return "Active this month"
        }
    }

    var url: URL { URL(string: "https://github.com/\(fullName)")! }
    var owner: String { fullName.components(separatedBy: "/").first ?? "" }
    var name: String { fullName.components(separatedBy: "/").last ?? fullName }
}

struct MonetizationIdea: Codable, Hashable {
    var title: String
    var how: String
    var difficulty: String
}

struct Analysis: Codable, Hashable {
    var oneLiner: String
    var plainExplanation: String
    var analogy: String
    var whoUses: String
    var monetization: [MonetizationIdea]
    var risks: String
    var score: Int
    var tags: [String]
}

struct ChatMessage: Codable, Identifiable, Hashable {
    enum Role: String, Codable { case user, assistant, error }
    var id = UUID()
    var role: Role
    var text: String
}

struct RepoEntry: Codable, Identifiable, Hashable {
    var rank: Int
    var repo: TrendingRepo
    var analysis: Analysis?
    var sessionId: String?
    var messages: [ChatMessage] = []
    var lastError: String?
    var videoPath: String?
    /// 不在默认 Top 10 里、因「不看上过榜的」补进来的项目
    var isExtra: Bool? = nil

    var id: String { repo.fullName }
}

struct DailyReport: Codable {
    var date: String
    var fetchedAt: Date
    var entries: [RepoEntry]
    /// 当天全部候选，按今日新增排序（旧日报没有）
    var pool: [TrendingRepo]? = nil

    /// 默认榜单：Top 10
    var topEntries: [RepoEntry] { entries.filter { $0.isExtra != true } }
}

enum Paths {
    private static func dir(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static let base = dir(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TrendBot"))
    private static let reportsZh = dir(base.appendingPathComponent("reports"))
    private static let reportsEn = dir(reportsZh.appendingPathComponent("en"))
    /// 中文日报在 reports/，英文日报在 reports/en/
    static var reports: URL { Lang.isEN ? reportsEn : reportsZh }
    static var reportsZhDir: URL { reportsZh }
    /// 两种语言的日报目录；上榜历史与语言无关，统计时合并
    static var allReportDirs: [URL] { [reportsZh, reportsEn] }
    /// claude 在这个空目录里运行，避免读到别的项目的 CLAUDE.md
    static let workspace = dir(base.appendingPathComponent("workspace"))

    static func report(for date: String) -> URL {
        reports.appendingPathComponent("\(date).json")
    }
}

enum DateKey {
    static func today() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// 日历上的前一天，格式 yyyy-MM-dd
    static func previous(_ key: String) -> String? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: key),
              let p = Calendar.current.date(byAdding: .day, value: -1, to: d) else { return nil }
        return f.string(from: p)
    }
}

/// 某个仓库在选中日期的上榜状态
enum ListingBadge: Equatable {
    case new
    case streak(Int)

    var label: String {
        switch self {
        case .new: return tr("新上榜", "New")
        case .streak(let n): return tr("连续上榜 \(n) 天", "\(n)-day streak")
        }
    }
    var icon: String {
        switch self {
        case .new: return "sparkles"
        case .streak: return "flame.fill"
        }
    }
}
