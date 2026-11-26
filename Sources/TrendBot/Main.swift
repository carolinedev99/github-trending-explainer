import SwiftUI
import AppKit

struct TrendBotApp: App {
    @StateObject private var store = Store()
    @AppStorage(UIScale.key) private var scale = 1.0     // 字号缩放，自动记住

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup(tr("GitHub 热榜解读", "GitHub Trending Explainer")) {
            ContentView()
                .environmentObject(store)
                .environment(\.uiScale, scale)
                .uiFont(17)                        // 全局默认字号（系统默认 13）
                .lineSpacing(7 * scale)            // 全局行间距，长段落更好读
                .frame(minWidth: 1180, minHeight: 760)
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Divider()
                Button(tr("放大字号", "Larger Text")) { scale = UIScale.clamp(scale + UIScale.step) }
                    .keyboardShortcut("=", modifiers: .command)
                    .disabled(scale >= UIScale.range.upperBound)
                Button(tr("缩小字号", "Smaller Text")) { scale = UIScale.clamp(scale - UIScale.step) }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(scale <= UIScale.range.lowerBound)
                Button(tr("默认字号", "Default Text Size")) { scale = 1.0 }
                    .keyboardShortcut("0", modifiers: .command)
            }
        }
    }
}

@main
enum Entry {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        if let i = CommandLine.arguments.firstIndex(of: "--pagetest"), i + 2 < CommandLine.arguments.count {
            _ = NSApplication.shared
            NSApplication.shared.setActivationPolicy(.prohibited)
            Task { @MainActor in
                let repo = TrendingRepo(fullName: CommandLine.arguments[i + 1], description: "", language: nil, stars: "", forks: "", starsToday: "")
                guard let shot = await PageCapture.capture(repo) else { print("截图失败"); exit(1) }
                print("size", shot.pixelSize, "anchors", shot.anchors.count)
                shot.anchors.prefix(15).forEach { print(Int($0.y), $0.text) }
                if let cg = shot.image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: CommandLine.arguments[i + 2]))
                }
                exit(0)
            }
            RunLoop.main.run()
        } else if CommandLine.arguments.contains("--videotest") {
            _ = NSApplication.shared
            NSApplication.shared.setActivationPolicy(.prohibited)
            // 命令行自检：用最近一份日报里第一个已分析的仓库生成视频
            Task { @MainActor in
                do {
                    let dec = JSONDecoder()
                    dec.dateDecodingStrategy = .iso8601
                    let files = try FileManager.default.contentsOfDirectory(atPath: Paths.reports.path).sorted(by: >)
                    let want = ProcessInfo.processInfo.environment["TRENDBOT_REPO"]
                    let reports = files.compactMap { try? dec.decode(DailyReport.self, from: Data(contentsOf: Paths.reports.appendingPathComponent($0))) }
                    let pick = want.map { w in reports.lazy.compactMap { $0.entries.first { $0.id == w && $0.analysis != nil } }.first }
                        ?? reports.first?.entries.first { $0.analysis != nil }
                    guard let e = pick else {
                        print("没有已分析的日报，请先在应用里抓取一次"); exit(1)
                    }
                    let url = try await VideoMaker.make(entry: e, voice: VoiceEngine.voices[0].id, model: "sonnet") { print($0) }
                    print(url.path)
                    exit(0)
                } catch {
                    print("失败：\(error.localizedDescription)"); exit(1)
                }
            }
            RunLoop.main.run()
        } else if CommandLine.arguments.contains("--fetchtest") {
            // 只抓榜单不分析：核对排序和估算
            Task {
                do {
                    for name in CommandLine.arguments.drop { $0 != "--calibrate" }.dropFirst() {
                        print("校准", name, await TrendingScraper.estimateToday(name) ?? -1)
                    }
                    let repos = try await TrendingScraper.fetch(limit: 10)
                    for (i, r) in repos.enumerated() {
                        print("\(i + 1). \(r.fullName)  \(r.todayLabel)  ★\(r.stars)  [\(r.source ?? "热榜")]  \(r.description.prefix(40))")
                    }
                    exit(0)
                } catch { print("失败：\(error.localizedDescription)"); exit(1) }
            }
            RunLoop.main.run()
        } else if CommandLine.arguments.contains("--selftest") {
            // 命令行自检：抓榜单 + 分析第 1 名 + 追问一次
            Task {
                do {
                    let repos = try await TrendingScraper.fetch(limit: 10)
                    for (i, r) in repos.enumerated() {
                        print("\(i + 1). \(r.fullName)  [\(r.language ?? "-")]  ★\(r.stars)  \(r.todayLabel)  \(r.description.prefix(60))")
                    }
                    let model = CommandLine.arguments.contains("--haiku") ? "haiku" : "sonnet"
                    let (a, sid) = try await Analyzer.analyze(repos[0], model: model)
                    print("\n== 分析 \(repos[0].fullName)（session \(sid ?? "nil")）==")
                    print("一句话：\(a.oneLiner)\n评分：\(a.score)  标签：\(a.tags)")
                    a.monetization.forEach { print("- [\($0.difficulty)] \($0.title)") }
                    let entry = RepoEntry(rank: 1, repo: repos[0], analysis: a, sessionId: sid)
                    let (ans, sid2) = try await Analyzer.ask(tr("用一句话回答：它最适合卖给谁？", "Answer in one sentence: who is the best customer for it?"), entry: entry, model: model)
                    print("\n== 追问（session \(sid2 ?? "nil")，与上面相同说明接上了会话）==\n\(ans)")
                    exit(0)
                } catch {
                    print("自检失败：\(error.localizedDescription)")
                    exit(1)
                }
            }
            RunLoop.main.run()
        } else {
            TrendBotApp.main()
        }
    }
}
