import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    static var models: [(id: String, label: String)] { [
        ("sonnet", tr("Sonnet（推荐，省额度）", "Sonnet (recommended, lighter on usage)")),
        ("opus", tr("Opus（更聪明，更耗额度）", "Opus (smartest, uses more)")),
        ("haiku", tr("Haiku（最快）", "Haiku (fastest)")),
    ] }

    @Published var reports: [String: DailyReport] = [:]
    @Published var selectedDate: String = DateKey.today()
    @Published var availableDates: [String] = []
    /// 上榜历史：日期 → 当天榜单里的仓库（合并中英文日报）
    @Published private(set) var listings: [String: Set<String>] = [:]
    @Published var isFetching = false
    @Published var banner: String?
    @Published var analyzing: Set<String> = []
    @Published var chatting: Set<String> = []
    @Published var videoBusy: [String: Bool] = [:]
    @Published var videoStatus: [String: String] = [:]
    @Published var model: String = UserDefaults.standard.string(forKey: "model") ?? "sonnet" {
        didSet { UserDefaults.standard.set(model, forKey: "model") }
    }

    /// 「不看上过榜的」：隐藏之前任何一天上过榜的项目，用当天其余候选补满
    @Published var hideListed: Bool = UserDefaults.standard.bool(forKey: "hideListed") {
        didSet {
            UserDefaults.standard.set(hideListed, forKey: "hideListed")
            if hideListed { Task { await prepareFresh(selectedDate) } }
        }
    }

    let topN = 10
    private let maxParallel = 3

    init() {
        loadListings()
        refreshDates()
        let today = DateKey.today()
        selectedDate = availableDates.contains(today) ? today : (availableDates.first ?? today)
        if availableDates.contains(selectedDate) { _ = load(selectedDate) }
    }

    var current: DailyReport? { reports[selectedDate] }

    /// 切换界面语言：两种语言的日报分开存，切换后重新载入
    func languageChanged() {
        reports = [:]
        banner = nil
        refreshDates()
        let today = DateKey.today()
        selectedDate = availableDates.contains(today) ? today : (availableDates.first ?? today)
        if availableDates.contains(selectedDate) { _ = load(selectedDate) }
        Task { await prepareFresh(selectedDate) }
    }

    /// 新上榜：之前从没出现过（且之前有过日报）；连续上榜：按日历连续 2 天及以上
    func badge(for id: String, on date: String) -> ListingBadge? {
        guard listings[date]?.contains(id) == true else { return nil }
        var n = 1
        var d = date
        while let p = DateKey.previous(d), listings[p]?.contains(id) == true {
            n += 1
            d = p
        }
        if n >= 2 { return .streak(n) }
        let earlier = listings.filter { $0.key < date }
        if earlier.isEmpty || earlier.values.contains(where: { $0.contains(id) }) { return nil }
        return .new
    }

    private func loadListings() {
        struct Slim: Decodable {
            struct E: Decodable { struct R: Decodable { var fullName: String }; var repo: R }
            var date: String
            var entries: [E]
        }
        var map: [String: Set<String>] = [:]
        for dir in Paths.allReportDirs {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            for f in files where f.hasSuffix(".json") {
                guard let data = try? Data(contentsOf: dir.appendingPathComponent(f)),
                      let r = try? JSONDecoder().decode(Slim.self, from: data) else { continue }
                map[r.date, default: []].formUnion(r.entries.map(\.repo.fullName))
            }
        }
        listings = map
    }

    /// 某天之前所有上过榜的项目
    private func listedBefore(_ date: String) -> Set<String> {
        listings.filter { $0.key < date }.values.reduce(into: Set<String>()) { $0.formUnion($1) }
    }

    /// 侧栏要显示的项目和序号
    func visibleEntries(_ report: DailyReport) -> [(rank: Int, entry: RepoEntry)] {
        guard hideListed else { return report.topEntries.map { ($0.rank, $0) } }
        let seen = listedBefore(report.date)
        let order = report.pool ?? report.topEntries.map(\.repo)
        let fresh = order.filter { !seen.contains($0.fullName) }.prefix(topN)
        return fresh.enumerated().compactMap { i, repo in
            report.entries.first { $0.id == repo.fullName }.map { (i + 1, $0) }
        }
    }

    /// 被隐藏的上过榜项目个数（只算默认 Top 10）
    func hiddenCount(_ report: DailyReport) -> Int {
        guard hideListed else { return 0 }
        let seen = listedBefore(report.date)
        return report.topEntries.filter { seen.contains($0.id) }.count
    }

    /// 打开「不看上过榜的」后，把补进来的候选加入日报并分析（只处理今天，历史日报不额外消耗额度）
    func prepareFresh(_ date: String) async {
        guard hideListed, date == DateKey.today(), var r = load(date), let pool = r.pool else { return }
        let seen = listedBefore(date)
        let want = pool.enumerated().filter { !seen.contains($0.element.fullName) }.prefix(topN)
        var added = false
        for (i, repo) in want where !r.entries.contains(where: { $0.id == repo.fullName }) {
            r.entries.append(RepoEntry(rank: i + 1, repo: repo, isExtra: true))
            added = true
        }
        if added {
            reports[date] = r
            save(date)
        }
        await analyzeMissing(date)
    }

    func entry(_ id: String) -> RepoEntry? {
        current?.entries.first { $0.id == id }
    }

    // MARK: - 存取

    func refreshDates() {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: Paths.reports.path)) ?? []
        availableDates = files.filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(5)) }
            .sorted(by: >)
    }

    @discardableResult
    func load(_ date: String) -> DailyReport? {
        if let r = reports[date] { return r }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: Paths.report(for: date)),
              let r = try? dec.decode(DailyReport.self, from: data) else { return nil }
        reports[date] = r
        return r
    }

    func select(_ date: String) {
        selectedDate = date
        load(date)
        Task { await prepareFresh(date) }
    }

    private func save(_ date: String) {
        guard let r = reports[date] else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? enc.encode(r).write(to: Paths.report(for: date), options: .atomic)
        let ids = Set(r.entries.map(\.id))
        if listings[date].map({ !ids.isSubset(of: $0) }) ?? true {
            listings[date, default: []].formUnion(ids)
        }
        if !availableDates.contains(date) { refreshDates() }
    }

    private func update(_ date: String, _ id: String, _ change: (inout RepoEntry) -> Void) {
        guard var r = reports[date], let i = r.entries.firstIndex(where: { $0.id == id }) else { return }
        change(&r.entries[i])
        reports[date] = r
        save(date)
    }

    // MARK: - 抓取与分析

    func fetchToday() async {
        guard !isFetching else { return }
        isFetching = true
        banner = tr("正在抓取 GitHub 今日热榜…", "Fetching today's GitHub trending…")
        defer { isFetching = false }

        let date = DateKey.today()
        do {
            let pool = try await TrendingScraper.fetchPool()
            let repos = Array(pool.filter { !$0.isExtendedPick }.prefix(topN))
            let old = load(date)?.entries ?? []
            // 已经分析过的仓库保留结果和聊天记录，不重复消耗额度
            let entries = repos.enumerated().map { i, repo -> RepoEntry in
                if var e = old.first(where: { $0.id == repo.fullName }) {
                    e.rank = i + 1
                    e.repo = repo
                    e.isExtra = nil
                    return e
                }
                return RepoEntry(rank: i + 1, repo: repo)
            }
            // 之前补进来的项目保留（排名按当前候选里的位置更新）
            let topIds = Set(repos.map(\.fullName))
            let extras = old.filter { $0.isExtra == true && !topIds.contains($0.id) }.map { e -> RepoEntry in
                var e = e
                if let i = pool.firstIndex(where: { $0.fullName == e.id }) { e.rank = i + 1; e.repo = pool[i] }
                return e
            }
            reports[date] = DailyReport(date: date, fetchedAt: Date(), entries: entries + extras, pool: pool)
            save(date)
            selectedDate = date
            banner = nil
            await prepareFresh(date)
            await analyzeMissing(date)
        } catch {
            banner = tr("抓取失败：", "Fetch failed: ") + error.localizedDescription
        }
    }

    func analyzeMissing(_ date: String) async {
        let ids = (reports[date]?.entries ?? []).filter { $0.analysis == nil }.map(\.id)
        await withTaskGroup(of: Void.self) { group in
            var it = ids.makeIterator()
            for _ in 0..<maxParallel {
                if let id = it.next() { group.addTask { await self.analyze(id, date: date) } }
            }
            while await group.next() != nil {
                if let id = it.next() { group.addTask { await self.analyze(id, date: date) } }
            }
        }
    }

    func analyze(_ id: String, date: String? = nil) async {
        let date = date ?? selectedDate
        guard let e = load(date)?.entries.first(where: { $0.id == id }), !analyzing.contains(id) else { return }
        analyzing.insert(id)
        defer { analyzing.remove(id) }
        do {
            let (analysis, sid) = try await Analyzer.analyze(e.repo, model: model)
            update(date, id) {
                $0.analysis = analysis
                $0.sessionId = sid
                $0.lastError = nil
            }
        } catch {
            update(date, id) { $0.lastError = error.localizedDescription }
        }
    }

    func ask(_ question: String, about id: String) async {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let date = selectedDate
        guard !q.isEmpty, let e = entry(id), !chatting.contains(id) else { return }
        update(date, id) { $0.messages.append(ChatMessage(role: .user, text: q)) }
        chatting.insert(id)
        defer { chatting.remove(id) }
        do {
            let (answer, sid) = try await Analyzer.ask(q, entry: e, model: model)
            update(date, id) {
                $0.messages.append(ChatMessage(role: .assistant, text: answer))
                if let sid { $0.sessionId = sid }
            }
        } catch {
            update(date, id) { $0.messages.append(ChatMessage(role: .error, text: error.localizedDescription)) }
        }
    }

    // MARK: - 出片

    func makeVideo(_ id: String) async {
        let date = selectedDate
        guard let e = entry(id), e.analysis != nil, videoBusy[id] != true else { return }
        videoBusy[id] = true
        defer { videoBusy[id] = false }
        do {
            let voice = UserDefaults.standard.string(forKey: "ttsVoice") ?? VoiceEngine.voices[0].id
            let url = try await VideoMaker.make(entry: e, voice: voice, model: model) { [weak self] msg in
                self?.videoStatus[id] = msg
            }
            update(date, id) { $0.videoPath = url.path }
        } catch {
            videoStatus[id] = "生成失败：\(error.localizedDescription)"
        }
    }

    func clearChat(_ id: String) {
        update(selectedDate, id) { $0.messages = [] }
    }
}
