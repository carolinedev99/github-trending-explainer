import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var selection: String?
    @AppStorage(Lang.key) private var lang = "en"

    private var busy: Bool { store.isFetching || !store.analyzing.isEmpty || !store.chatting.isEmpty }

    var body: some View {
        NavigationSplitView {
            SidebarView(selection: $selection)
                .navigationSplitViewColumnWidth(min: 360, ideal: 440, max: 560)
                .toolbar {
                    ToolbarItem(placement: .automatic) {
                        Toggle(isOn: $store.hideListed) {
                            Label(tr("不看上过榜的", "Hide already listed"),
                                  systemImage: store.hideListed ? "checkmark.circle.fill" : "circle")
                                .labelStyle(.titleAndIcon)
                        }
                        .toggleStyle(.button)
                        .disabled(store.isFetching)
                        .help(tr("隐藏以前上过榜的项目，用今天其他候选补满 \(store.topN) 个",
                                 "Skip projects from earlier days and fill up to \(store.topN) with today's other picks"))
                    }
                }
        } detail: {
            if let id = selection, let entry = store.entry(id) {
                RepoDetailView(entry: entry).id(id)
            } else {
                ContentUnavailableView(tr("选一个仓库看看", "Pick a repository"),
                                       systemImage: "sparkles",
                                       description: Text(tr("左侧是 GitHub 今日最热的仓库，点开就能看通俗解释和变现思路，还能继续追问。",
                                                            "On the left are today's hottest GitHub repositories. Open one for a plain explanation, monetization ideas and follow-up questions.")))
            }
        }
        .navigationTitle(tr("GitHub 热榜解读", "GitHub Trending Explainer"))
        .toolbar {
            ToolbarItemGroup {
                Picker(tr("语言", "Language"), selection: $lang) {
                    Text("EN").tag("en")
                    Text("ZH").tag("zh")
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(busy)
                .help(tr("切换界面语言（视频只有中文版）", "Switch language (videos are Chinese only)"))
                .onChange(of: lang) {
                    store.languageChanged()
                    selection = nil
                }

                Menu {
                    ForEach(store.availableDates, id: \.self) { d in
                        Button(d == DateKey.today() ? d + tr("（今天）", " (today)") : d) {
                            store.select(d)
                            selection = nil
                        }
                    }
                } label: {
                    Label(store.selectedDate, systemImage: "calendar")
                }
                .help(tr("查看历史日报", "Past daily lists"))
                .disabled(store.availableDates.isEmpty)

                Picker(tr("模型", "Model"), selection: $store.model) {
                    ForEach(Store.models, id: \.id) { Text($0.label).tag($0.id) }
                }
                .help(tr("所有调用都使用 Claude 订阅额度", "All calls use the Claude subscription"))

                Button {
                    Task { await store.fetchToday() }
                } label: {
                    Label(tr("抓取今日热榜", "Fetch today's trending"), systemImage: "arrow.clockwise")
                }
                .disabled(store.isFetching)
                .keyboardShortcut("r")
                .help(tr("抓取今日 Top \(store.topN) 并让 Claude 分析（⌘R）", "Fetch today's top \(store.topN) and analyze with Claude (⌘R)"))
            }
        }
    }
}

// MARK: - 侧栏

struct SidebarView: View {
    @EnvironmentObject var store: Store
    @Binding var selection: String?

    var body: some View {
        VStack(spacing: 0) {
            if let banner = store.banner {
                HStack(spacing: 8) {
                    if store.isFetching { ProgressView().controlSize(.small) }
                    Text(banner).uiFont(17).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(10)
                .background(.quaternary.opacity(0.5))
            }
            if let report = store.current, !report.entries.isEmpty {
                let rows = store.visibleEntries(report)
                List(selection: $selection) {
                    Section {
                        ForEach(rows, id: \.entry.id) { RepoRow(entry: $0.entry, rank: $0.rank).tag($0.entry.id) }
                        if rows.isEmpty {
                            Text(tr("这一天的项目之前都上过榜了", "Every project on this day was listed before"))
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("抓取于 ", "Fetched ") + report.fetchedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: Lang.isEN ? "en_US" : "zh_CN"))))
                            if store.hideListed {
                                let n = store.hiddenCount(report)
                                Text(report.pool == nil && report.date != DateKey.today()
                                     ? tr("已隐藏 \(n) 个上过榜的项目（这份旧日报没有更多候选可补）", "\(n) previously listed hidden (this older list has no extra candidates)")
                                     : tr("已隐藏 \(n) 个上过榜的项目，用其余候选补上", "\(n) previously listed hidden, filled from other candidates"))
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "chart.line.uptrend.xyaxis").uiFont(52).foregroundStyle(.tint)
                    Text(tr("还没有今天的数据", "No data for today yet")).uiFont(20, .semibold)
                    Button(tr("抓取今日热榜", "Fetch today's trending")) { Task { await store.fetchToday() } }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isFetching)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

struct RepoRow: View {
    @EnvironmentObject var store: Store
    let entry: RepoEntry
    let rank: Int

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(rank)")
                .uiFont(17, .bold, design: .rounded)
                .frame(width: 24, height: 24)
                .background(Circle().fill(rank <= 3 ? Color.orange.opacity(0.25) : Color.secondary.opacity(0.15)))
            VStack(alignment: .leading, spacing: 4) {
                (Text(entry.repo.owner + " / ").foregroundStyle(.secondary) + Text(entry.repo.name).bold())
                    .lineLimit(1)
                Group {
                    if let a = entry.analysis {
                        Text(a.oneLiner.zhPunct)
                    } else if store.analyzing.contains(entry.id) {
                        Text(tr("Claude 正在解读…", "Claude is analyzing…")).italic()
                    } else if entry.lastError != nil {
                        Text(tr("分析失败，点开重试", "Analysis failed; open to retry")).foregroundStyle(.red)
                    } else {
                        Text(entry.repo.description)
                    }
                }
                .uiFont(17)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                HStack(spacing: 10) {
                    if let lang = entry.repo.language { Label(lang, systemImage: "chevron.left.forwardslash.chevron.right") }
                    Label(entry.repo.todayLabel, systemImage: "star.fill")
                    if entry.repo.isSearchPick { Text(entry.repo.sourceLabel).padding(.horizontal, 6).background(Capsule().fill(Color.green.opacity(0.18))) }
                    if let b = store.badge(for: entry.id, on: store.selectedDate) { ListingBadgeView(badge: b) }
                    if let s = entry.analysis?.score { ScoreView(score: s) }
                }
                .uiFont(15)
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
            }
            Spacer(minLength: 0)
            if store.analyzing.contains(entry.id) { ProgressView().controlSize(.small) }
        }
        .padding(.vertical, 4)
    }
}

/// 风险提醒：按「方面：」拆成一条条，方面名加粗
struct RiskList: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.items(text).enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(.secondary)
                    BodyText(Self.styled(item), size: 17)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 新数据每行一条；旧数据是一整段，按句子拆开，遇到「XX：」这类开头另起一条
    static func items(_ text: String) -> [String] {
        // 行内编号「1)…2)…」「一，…二，…」先拆成多行
        let marked = text
            .replacingOccurrences(of: #"(^|[。；;：:！？.])\s*(?=\d{1,2}[)）])"#, with: "$1\n", options: .regularExpression)
            .replacingOccurrences(of: #"(^|[。；！？])\s*(?=[一二三四五六七八九十][，、])"#, with: "$1\n", options: .regularExpression)
        let lines = marked.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { $0.replacingOccurrences(of: #"^([-*•]|\d{1,2}[.)）、]|[一二三四五六七八九十][，、])\s*"#, with: "", options: .regularExpression) }
            .map { $0.replacingOccurrences(of: #"(?<=[。.])\s*[^。.，,]{1,8}[：:]$"#, with: "", options: .regularExpression) }
            .filter { !$0.isEmpty && $0.range(of: #"^[^。.]{1,12}[：:]$"#, options: .regularExpression) == nil }
        if lines.count > 1 { return lines }
        let parts = sentences(text)
        var out: [String] = []
        for sentence in parts {
            if out.isEmpty || label(sentence) != nil { out.append(sentence) }
            else { out[out.count - 1] += (Lang.isEN ? " " : "") + sentence }
        }
        // 完全没有「方面：」结构时，一句一条
        return out.count == 1 && parts.count >= 3 ? parts : out
    }

    private static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        var cur = ""
        let chars = Array(text)
        for (i, c) in chars.enumerated() {
            cur.append(c)
            let next = i + 1 < chars.count ? chars[i + 1] : nil
            let after = i + 2 < chars.count ? chars[i + 2] : nil
            let zhEnd = "。！？；".contains(c) && next != "”"
            let zhQuoteEnd = c == "”" && i > 0 && "。！？；".contains(chars[i - 1])
            let enEnd = ".!?".contains(c) && next == " " && (after.map { $0.isUppercase || $0 == "\"" || $0 == "(" } ?? false)
            if zhEnd || zhQuoteEnd || enEnd {
                out.append(cur.trimmingCharacters(in: .whitespaces))
                cur = ""
            }
        }
        let rest = cur.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { out.append(rest) }
        return out
    }

    /// 开头的「方面」标签，如「许可证：」「竞争方面，」「Legal and compliance:」
    static func label(_ s: String) -> Range<String.Index>? {
        let patterns = [#"^[^，。：:！？]{1,12}[：:]"#, #"^[^，。：]{1,6}方面[，：:]"#, #"^另外[，：]"#,
                        #"^[A-Z][A-Za-z/&' -]{1,30}:"#, #"^(Also|Finally|Additionally),"#]
        for p in patterns {
            if let r = s.range(of: p, options: .regularExpression) { return r }
        }
        return nil
    }

    static func styled(_ s: String) -> AttributedString {
        let t = s.zhPunct
        guard let r = label(t) else { return AttributedString(t) }
        var head = AttributedString(String(t[r]))
        head.inlinePresentationIntent = .stronglyEmphasized
        return head + AttributedString(String(t[r.upperBound...]))
    }
}

struct ListingBadgeView: View {
    let badge: ListingBadge

    var body: some View {
        Label(badge.label, systemImage: badge.icon)
            .labelStyle(.titleAndIcon)
            .foregroundStyle(badge == .new ? Color.blue : Color.orange)
            .padding(.horizontal, 6)
            .background(Capsule().fill((badge == .new ? Color.blue : Color.orange).opacity(0.15)))
    }
}

struct ScoreView: View {
    let score: Int
    var body: some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= score ? "dollarsign.circle.fill" : "dollarsign.circle")
                    .foregroundStyle(i <= score ? Color.green : Color.secondary.opacity(0.5))
            }
        }
        .help(tr("变现潜力 ", "Monetization potential ") + "\(score)/5")
    }
}

// MARK: - 详情 + 追问

struct RepoDetailView: View {
    @EnvironmentObject var store: Store
    let entry: RepoEntry
    @State private var input = ""

    private var quickQuestions: [String] { Lang.isEN ? [
        "I can't code. How could I make money with it, and what's the first step?",
        "How does it compare with similar products? Who are the competitors?",
        "If I turned it into a paid service, where would I find customers?",
        "Give me a 30-day launch plan",
    ] : [
        "我不会写代码，能怎么用它赚钱？第一步做什么？",
        "它和市面上同类产品比有什么优势？有哪些竞品？",
        "如果做成付费服务，目标客户在哪里找？",
        "给我一个 30 天的落地计划",
    ] }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        header
                        analysisSection
                        chatSection
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(24)
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .textSelection(.enabled)
                }
                .onChange(of: entry.messages.count) {
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: store.chatting.contains(entry.id)) {
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            Divider()
            inputBar
        }
        .background(Theme.paper)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.repo.fullName).uiFont(28, .bold)
                Spacer()
                Link(destination: entry.repo.url) { Label(tr("在 GitHub 打开", "Open on GitHub"), systemImage: "arrow.up.right.square") }
            }
            if !entry.repo.description.isEmpty {
                Text(entry.repo.description).foregroundStyle(.secondary)
            }
            if entry.repo.isNewRepo {
                Label(tr("新项目，使用前请自行核实来源", "New project: verify its source before using it"),
                      systemImage: "exclamationmark.shield")
                    .uiFont(15)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.orange.opacity(0.12)))
            }
            HStack(spacing: 16) {
                if let lang = entry.repo.language { Label(lang, systemImage: "chevron.left.forwardslash.chevron.right") }
                Label(entry.repo.stars + tr(" 星", " stars"), systemImage: "star")
                Label(tr("今日 ", "Today ") + entry.repo.todayLabel, systemImage: "flame")
                Label(entry.repo.forks + tr(" fork", " forks"), systemImage: "tuningfork")
                if let b = store.badge(for: entry.id, on: store.selectedDate) { ListingBadgeView(badge: b) }
            }
            .uiFont(17)
            .foregroundStyle(.secondary)
            if let tags = entry.analysis?.tags, !tags.isEmpty {
                HStack {
                    ForEach(tags, id: \.self) { t in
                        Text(t).uiFont(15).padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var analysisSection: some View {
        if let a = entry.analysis {
            Card(title: tr("一句话", "In one sentence"), icon: "text.quote") { BodyText(a.oneLiner, size: 24).fontWeight(.medium) }
            Card(title: tr("通俗解释", "Plain explanation"), icon: "lightbulb") { MarkdownText(text: a.plainExplanation) }
            Card(title: tr("打个比方", "An analogy"), icon: "figure.and.child.holdinghands") { BodyText(a.analogy.indented, size: 17) }
            Card(title: tr("谁会用它", "Who uses it"), icon: "person.2") { BodyText(a.whoUses.indented, size: 17) }
            Card(title: tr("变现思路", "Monetization ideas"), icon: "dollarsign.circle", trailing: AnyView(ScoreView(score: a.score))) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(a.monetization.enumerated()), id: \.offset) { i, idea in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("\(i + 1). \(idea.title)").bold()
                                Spacer()
                                DifficultyBadge(level: idea.difficulty)
                            }
                            BodyText(idea.how.indented, size: 17).foregroundStyle(.secondary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.green.opacity(0.07)))
                    }
                }
            }
            Card(title: tr("风险提醒", "Risks"), icon: "exclamationmark.triangle") { RiskList(text: a.risks) }
            if !Lang.isEN { VideoCard(entry: entry) }
            HStack {
                Spacer()
                Button(tr("重新分析", "Re-analyze")) { Task { await store.analyze(entry.id) } }
                    .disabled(store.analyzing.contains(entry.id))
                    .controlSize(.small)
            }
        } else if store.analyzing.contains(entry.id) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(tr("Claude 正在阅读 README 并思考变现思路，通常需要 20~60 秒…", "Claude is reading the README and thinking about monetization; this usually takes 20–60 seconds…")).foregroundStyle(.secondary)
            }
            .padding(.vertical, 20)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let err = entry.lastError {
                    Text(tr("分析失败：", "Analysis failed: ") + err).foregroundStyle(.red)
                }
                Button(entry.lastError == nil ? tr("让 Claude 分析这个仓库", "Analyze with Claude") : tr("重试", "Retry")) {
                    Task { await store.analyze(entry.id) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var chatSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(tr("继续追问", "Follow-up questions"), systemImage: "bubble.left.and.bubble.right").uiFont(20, .semibold)
                Spacer()
                if !entry.messages.isEmpty {
                    Button(tr("清空对话", "Clear chat")) { store.clearChat(entry.id) }.controlSize(.small)
                }
            }
            .padding(.top, 8)
            if entry.messages.isEmpty {
                Text(tr("对这个项目感兴趣？直接问，Claude 记得它刚读过的 README，也可以上网查资料。", "Curious about this project? Ask away. Claude remembers the README it just read and can search the web."))
                    .uiFont(17).foregroundStyle(.secondary)
                FlowButtons(items: quickQuestions) { q in Task { await store.ask(q, about: entry.id) } }
                    .disabled(store.chatting.contains(entry.id))
            }
            ForEach(entry.messages) { MessageBubble(message: $0) }
            if store.chatting.contains(entry.id) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(tr("Claude 正在思考…", "Claude is thinking…")).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField(tr("问点什么，比如「怎么把它做成付费产品？」", "Ask something, e.g. \"How could this become a paid product?\""), text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
                .onSubmit(send)
            Button(action: send) {
                Image(systemName: "paperplane.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.chatting.contains(entry.id))
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(12)
    }

    private func send() {
        let q = input
        guard !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !store.chatting.contains(entry.id) else { return }
        input = ""
        Task { await store.ask(q, about: entry.id) }
    }
}

struct VideoCard: View {
    @EnvironmentObject var store: Store
    let entry: RepoEntry
    @AppStorage("ttsVoice") private var voice = VoiceEngine.voices[0].id
    @State private var edgeAvailable = false

    private var busy: Bool { store.videoBusy[entry.id] == true }

    var body: some View {
        Card(title: "做成科普视频", icon: "film") {
            VStack(alignment: .leading, spacing: 10) {
                Text("一键生成竖屏科普视频：旁白逐字朗读上面的完整解读（不改写、不删减），画面由 Claude 设计——信息图、原创插画、真实 GitHub 页面，配逐字字幕、配乐和音效。每个视频调用一次 Claude（用你的 Pro 额度），成片约 3 分钟，渲染需要几分钟。")
                    .uiFont(17).foregroundStyle(.secondary)
                HStack {
                    Text("竖屏 9:16").uiFont(17, .medium)
                    Button(busy ? "生成中…" : "生成视频") {
                        Task { await store.makeVideo(entry.id) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
                    if busy { ProgressView().controlSize(.small) }
                }
                if let status = store.videoStatus[entry.id] {
                    Text(status).uiFont(17)
                        .foregroundStyle(status.hasPrefix("生成失败") ? .red : .secondary)
                }
                if let path = entry.videoPath, FileManager.default.fileExists(atPath: path), !busy {
                    HStack {
                        Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: {
                            Label("播放", systemImage: "play.fill")
                        }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) } label: {
                            Label("在 Finder 中显示", systemImage: "folder")
                        }
                        Text((path as NSString).lastPathComponent).uiFont(15).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                if edgeAvailable {
                    Picker("配音", selection: $voice) {
                        ForEach(VoiceEngine.voices, id: \.id) { Text($0.label).tag($0.id) }
                    }
                    .frame(maxWidth: 300)
                } else {
                    Text("配音：macOS 自带 · 婷婷（安装 edge-tts 后可选更自然的声音）").uiFont(15).foregroundStyle(.secondary)
                }
                Text("想用自己的背景音乐？放进 ~/Movies/GitHub Trending Videos/Background Music/ 即可，否则自动生成轻快配乐。")
                    .uiFont(15).foregroundStyle(.secondary)
            }
        }
        .task { edgeAvailable = await Task.detached { VoiceEngine.detect().isEdge }.value }
    }
}

struct Card<Content: View>: View {
    let title: String
    let icon: String
    var trailing: AnyView? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: icon).uiFont(20, .semibold).foregroundStyle(.tint)
                Spacer()
                if let trailing { trailing }
            }
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 12).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.15)))
    }
}

struct DifficultyBadge: View {
    let level: String
    var color: Color { level == "低" ? .green : level == "中" ? .orange : .red }
    var body: some View {
        Text(Lang.isEN ? (level == "低" ? "Easy" : level == "中" ? "Medium" : "Hard") : "难度 \(level)").uiFont(15, .bold)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }
}

struct MessageBubble: View {
    let message: ChatMessage
    var body: some View {
        HStack {
            if message.role == .user { Spacer(minLength: 60) }
            Group {
                switch message.role {
                case .user: BodyText(message.text, size: 17)
                case .assistant: MarkdownText(text: message.text)
                case .error: Text(tr("出错了：", "Error: ") + message.text).foregroundStyle(.red)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12).fill(
                message.role == .user ? Color.accentColor.opacity(0.18) : Theme.card))
            if message.role != .user { Spacer(minLength: 0) }
        }
    }
}

struct FlowButtons: View {
    let items: [String]
    let action: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { q in
                Button { action(q) } label: {
                    Label(q, systemImage: "questionmark.bubble").uiFont(17)
                }
                .buttonStyle(.bordered)
            }
        }
    }
}

// MARK: - 简易 Markdown 渲染（标题 / 列表 / 代码块 / 行内样式）

struct MarkdownText: View {
    let text: String

    private enum Block {
        case heading(Int, String)
        case bullet(String, String)
        case code(String)
        case paragraph(String)
        case rule
    }

    private var blocks: [Block] {
        var out: [Block] = []
        var para: [String] = []
        var code: [String]? = nil
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] }
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil }
                else { flush(); code = [] }
                continue
            }
            if code != nil { code!.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if line == "---" || line == "***" { flush(); out.append(.rule); continue }
            if let m = line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                flush()
                let level = line[m].filter { $0 == "#" }.count
                out.append(.heading(level, String(line[m.upperBound...])))
                continue
            }
            if let m = line.range(of: #"^([-*+]|\d+[.)])\s+"#, options: .regularExpression) {
                flush()
                let marker = line[m].trimmingCharacters(in: .whitespaces)
                let indent = raw.prefix { $0 == " " }.count >= 2 ? "    " : ""
                out.append(.bullet(indent + (marker.first?.isNumber == true ? marker : "•"),
                                   String(line[m.upperBound...])))
                continue
            }
            para.append(line)
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flush()
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let s):
                    Text(inline(s)).uiFont(level <= 2 ? 23 : 20, level <= 2 ? .bold : .semibold).padding(.top, 4)
                case .bullet(let marker, let s):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(marker).foregroundStyle(.secondary)
                        BodyText(inline(s.zhPunct), size: 17)
                    }
                case .code(let s):
                    Text(s).uiFont(16, design: .monospaced)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.1)))
                case .paragraph(let s):
                    BodyText(inline(Theme.indent + s.zhPunct), size: 17)
                case .rule:
                    Divider()
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

// MARK: - 阅读区主题：暖色纸张底 + 段首缩进

enum Theme {
    /// 阅读区底色：浅色模式下是淡米色（比纯白柔和），深色模式下是暖深灰
    static let paper = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.13, green: 0.125, blue: 0.12, alpha: 1)
            : NSColor(red: 0.98, green: 0.957, blue: 0.91, alpha: 1)
    })
    /// 卡片底色：比纸张底再亮一点
    static let card = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.18, green: 0.172, blue: 0.165, alpha: 1)
            : NSColor(red: 1.0, green: 0.988, blue: 0.96, alpha: 1)
    })
    /// 中文排版习惯：段首空两个汉字（两个全角空格）
    static var indent: String { Lang.isEN ? "" : "\u{3000}\u{3000}" }
}

extension String {
    /// 每个段落开头加两个全角空格
    var indented: String {
        components(separatedBy: "\n")
            .map { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return t.isEmpty ? "" : Theme.indent + t
            }
            .joined(separator: "\n")
    }
}

// MARK: - 全局字号缩放（⌘+ / ⌘- / ⌘0）

enum UIScale {
    static let key = "uiScale"
    static let range: ClosedRange<Double> = 0.8...1.6
    static let step = 0.1
    static func clamp(_ x: Double) -> Double { min(range.upperBound, max(range.lowerBound, (x * 10).rounded() / 10)) }
}

private struct UIScaleKey: EnvironmentKey { static let defaultValue: Double = 1.0 }

extension EnvironmentValues {
    var uiScale: Double {
        get { self[UIScaleKey.self] }
        set { self[UIScaleKey.self] = newValue }
    }
}

private struct ScaledFont: ViewModifier {
    @Environment(\.uiScale) private var scale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: weight, design: design))
    }
}

extension View {
    /// 按全局缩放比例显示的字号
    func uiFont(_ size: CGFloat, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design))
    }
}

// MARK: - 正文文字

/// 正文专用的文字视图：系统字体（苹方），并把夹在中文里的半角标点（, : ; ( ) "）换成全角
struct BodyText: View {
    @Environment(\.uiScale) private var scale
    let content: AttributedString
    let size: CGFloat

    init(_ text: String, size: CGFloat) {
        content = AttributedString(text.zhPunct)
        self.size = size
    }

    init(_ attributed: AttributedString, size: CGFloat) {
        content = attributed
        self.size = size
    }

    var body: some View {
        Text(content).font(.system(size: size * scale))
    }
}

extension String {
    /// 中文语境里的半角标点换成全角（数字里的逗号、网址里的冒号等不受影响）
    var zhPunct: String {
        func cjk(_ c: Character?) -> Bool {
            guard let v = c?.unicodeScalars.first?.value else { return false }
            return (0x4E00...0x9FFF).contains(v) || (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v)
        }
        let chars = Array(self)
        guard chars.contains(where: { cjk($0) }) else { return self }
        var out = ""
        var parens = 0          // 已换成全角的左括号数量
        var quoteOpen = true
        var skipSpaces = false
        for (i, c) in chars.enumerated() {
            if skipSpaces, c == " " { continue }
            skipSpaces = false
            // 找左右最近的非空格字符
            var p = i - 1
            while p >= 0, chars[p] == " " { p -= 1 }
            var n = i + 1
            while n < chars.count, chars[n] == " " { n += 1 }
            let prev = p >= 0 ? chars[p] : nil
            let next = n < chars.count ? chars[n] : nil
            let zh = cjk(prev) || cjk(next)
            switch c {
            case ",": out += zh ? "，" : ","; skipSpaces = zh
            case ":": out += cjk(prev) ? "：" : ":"; skipSpaces = cjk(prev)
            case ";": out += cjk(prev) ? "；" : ";"; skipSpaces = cjk(prev)
            case "!": out += cjk(prev) ? "！" : "!"; skipSpaces = cjk(prev)
            case "?": out += cjk(prev) ? "？" : "?"; skipSpaces = cjk(prev)
            case "(":
                if zh { out += "（"; parens += 1; skipSpaces = true } else { out += "(" }
            case ")":
                if parens > 0 { out += "）"; parens -= 1 } else { out += ")" }
            case "\"":
                out += quoteOpen ? "“" : "”"
                quoteOpen.toggle()
            default:
                // 全角标点前的多余空格去掉
                if c == " ", let nx = next, "，。、：；！？）”".contains(nx), cjk(prev) || cjk(next) { continue }
                out.append(c)
            }
        }
        return out
    }
}
