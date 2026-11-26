import SwiftUI
import AppKit

// MARK: - 配色：明亮但克制（奶油底 + 墨色 + 橙色主色 + 蓝色辅色）

enum Palette {
    static let cream = Color(red: 1.0, green: 0.973, blue: 0.93)
    static let paper = Color.white
    static let ink = Color(red: 0.11, green: 0.11, blue: 0.15)
    static let gray = Color(red: 0.47, green: 0.47, blue: 0.53)
    static let line = Color(red: 0.11, green: 0.11, blue: 0.15).opacity(0.10)
    static let orange = Color(red: 1.0, green: 0.40, blue: 0.18)
    static let yellow = Color(red: 1.0, green: 0.84, blue: 0.25)
    static let blue = Color(red: 0.22, green: 0.48, blue: 0.98)
    static let green = Color(red: 0.13, green: 0.68, blue: 0.42)
}

enum Ease {
    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    static func p(_ t: Double, _ start: Double, _ dur: Double) -> Double { clamp((t - start) / dur) }
    static func outCubic(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    static func inOut(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }
    static func outBack(_ x: Double) -> Double {
        let c1 = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
    }
}

enum Beats { static let statDone = 0.95 }

struct FrameState {
    var t: Double
    var scene: Int
    var local: Double
    var sceneDur: Double
    var line: String
    var lineLocal: Double
    var cues: [Double]          // 本场景每个信息图元素出现的时间
    var layerCues: [Double]     // 本场景每层插画出现的时间
    var prevScene: Int?
    var endCard: Double?        // 结尾关注卡出现了多久
}

/// 整条视频共用的素材
final class FrameContext {
    let entry: RepoEntry
    let title: String
    let scenes: [VideoScene]
    let page: PageShot?
    let shots: [NSImage]
    let cameraTargets: [CGFloat]      // 每个场景，底图镜头对准的页面位置（像素）
    let sectionSpans: [ClosedRange<Double>?]   // 每个板块在全片里的起止时间（进度条用）

    init(entry: RepoEntry, title: String, scenes: [VideoScene], timeline: Timeline, page: PageShot?,
         shots: [NSImage]) {
        self.entry = entry
        self.title = title
        self.scenes = scenes
        self.page = page
        self.shots = shots
        let n = scenes.count
        let pageH = page?.pixelSize.height ?? 0
        cameraTargets = scenes.enumerated().map { i, sc in
            if let a = FrameContext.anchor(sc.visual.focus, in: page) { return max(0, a.y - 260) }
            return pageH * 0.45 * CGFloat(i) / CGFloat(max(n - 1, 1))
        }
        sectionSpans = Narration.sections.indices.map { sec in
            let idx = scenes.indices.filter { scenes[$0].section == sec }
            guard let f = idx.first, let l = idx.last else { return nil }
            let a = timeline.scenes[f].start, b = timeline.scenes[l].start + timeline.scenes[l].dur
            return a...max(a + 0.01, b)
        }
    }

    static func anchor(_ focus: String, in page: PageShot?) -> PageShot.Anchor? {
        guard let page, !focus.isEmpty, focus != "顶部" else { return nil }
        let f = focus.lowercased()
        return page.anchors.first { $0.text.lowercased() == f }
            ?? page.anchors.first { $0.text.lowercased().contains(f) || f.contains($0.text.lowercased()) }
    }
}

// MARK: - 一帧

struct VideoFrameView: View {
    let ctx: FrameContext
    let st: FrameState
    let size: CGSize

    private var scene: VideoScene { ctx.scenes[st.scene] }
    private var v: SceneVisual { scene.visual }
    private let pad: CGFloat = 64

    var body: some View {
        ZStack(alignment: .top) {
            baseLayer
            VStack(alignment: .leading, spacing: 0) {
                header
                chapters.padding(.top, 28)
                Spacer(minLength: 24)
                visualCard.modifier(Enter(local: st.local))
                Spacer(minLength: 24)
                subtitle
                footer.padding(.top, 22)
            }
            .padding(.horizontal, pad)
            .padding(.top, 96)
            .padding(.bottom, 100)
            if let e = st.endCard, e > 0 { endCard(e) }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .environment(\.colorScheme, .light)
    }

    // MARK: 底图：真实 GitHub 页面，镜头随场景移动

    @ViewBuilder
    private var baseLayer: some View {
        ZStack(alignment: .top) {
            Palette.cream
            if let page = ctx.page {
                let k = size.width / page.pixelSize.width
                Image(nsImage: page.image)
                    .resizable()
                    .frame(width: size.width, height: page.pixelSize.height * k)
                    .offset(y: -cameraY * k)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .clipped()
                Palette.cream.opacity(0.84)
                // 顶部标题区、底部字幕区盖上渐变，背景网页只在中间露出来
                VStack(spacing: 0) {
                    LinearGradient(stops: [.init(color: Palette.cream, location: 0), .init(color: Palette.cream, location: 0.6),
                                           .init(color: Palette.cream.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 520)
                    Spacer()
                    LinearGradient(stops: [.init(color: Palette.cream.opacity(0), location: 0), .init(color: Palette.cream, location: 0.45),
                                           .init(color: Palette.cream, location: 1)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 520)
                }
            }
        }
    }

    private var cameraY: CGFloat {
        let target = ctx.cameraTargets[st.scene]
        let from = st.prevScene.map { ctx.cameraTargets[$0] } ?? target
        let p = CGFloat(Ease.inOut(Ease.p(st.local, 0, 1.0)))
        return from + (target - from) * p + CGFloat(st.local) * 14   // 缓慢下移，画面一直在动
    }

    // MARK: 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Text(ctx.entry.repo.isSearchPick ? "\(ctx.entry.repo.sourceLabelZh) · 今日热度 No.\(ctx.entry.rank)" : "GitHub 今日热榜 No.\(ctx.entry.rank)")
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20).padding(.vertical, 9)
                    .background(Capsule().fill(Palette.ink))
                Text("\(ctx.entry.repo.todayLabelZh) ★ 今日")
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.orange)
                Spacer()
            }
            Text(ctx.title)
                .font(.system(size: 78, weight: .black))
                .foregroundStyle(Palette.ink)
                .lineLimit(1).minimumScaleFactor(0.45)
                .background(alignment: .bottom) {
                    Rectangle().fill(Palette.yellow.opacity(0.9)).frame(height: 28).offset(y: -6)
                }
        }
    }

    private var chapters: some View {
        let names = Narration.sections
        let n = names.count
        let spacing: CGFloat = 8
        let w = (size.width - pad * 2 - spacing * CGFloat(n - 1)) / CGFloat(n)
        let current = scene.section
        return HStack(alignment: .top, spacing: spacing) {
            ForEach(0..<n, id: \.self) { i in
                let frac: CGFloat = ctx.sectionSpans[i].map { r in
                    CGFloat(Ease.clamp((st.t - r.lowerBound) / (r.upperBound - r.lowerBound)))
                } ?? 0
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.line)
                        Capsule().fill(i == current ? Palette.orange : Palette.ink.opacity(0.7))
                            .frame(width: max(8, w * frac)).opacity(frac > 0 ? 1 : 0)
                    }
                    .frame(width: w, height: 8)
                    Text(names[i])
                        .font(.system(size: 22, weight: i == current ? .heavy : .medium))
                        .foregroundStyle(i == current ? Palette.ink : Palette.gray.opacity(0.8))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: w, alignment: .leading)
                }
            }
        }
    }

    // MARK: 信息图卡片

    private var visualCard: some View {
        VStack(alignment: .leading, spacing: 30) {
            if v.type != "page" && v.type != "shot" && v.type != "keypoint" {
                HStack(alignment: .firstTextBaseline) {
                    Text(v.title)
                        .font(.system(size: 56, weight: .black))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Spacer(minLength: 12)
                    Text(sourceLabel)
                        .font(.system(size: 22, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.gray)
                }
                Rectangle().fill(Palette.line).frame(height: 2)
            }
            switch v.type {
            case "stat": stat
            case "compare": compare
            case "checklist": checklist
            case "steps": steps
            case "bars": bars
            case "page": if st.scene == 0 { pageHero } else { pageZoom }
            case "shot": shotView
            case "keypoint": keypoint
            case "illustration": illustration
            default: keypoint
            }
        }
        .padding(v.type == "page" || v.type == "shot" ? 0 : 44)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 34).fill(Palette.paper)
            .shadow(color: .black.opacity(0.10), radius: 30, y: 14))
        .overlay(RoundedRectangle(cornerRadius: 34).stroke(Palette.line, lineWidth: 2))
    }

    private var sourceLabel: String {
        switch v.type {
        case "stat", "bars": return "数据：GitHub"
        case "illustration": return "示意图"
        default: return ""
        }
    }

    private func cue(_ i: Int) -> Double { i < st.cues.count ? st.cues[i] : 0.4 + Double(i) * 0.5 }
    private func appear(_ i: Int, _ dur: Double = 0.35) -> Double { Ease.p(st.local, cue(i), dur) }

    // 大数字
    private var stat: some View {
        let p = Ease.outCubic(Ease.p(st.local, 0.1, 0.85))
        return VStack(alignment: .leading, spacing: 18) {
            Text(countUp(v.value, p))
                .font(.system(size: 210, weight: .black, design: .rounded))
                .foregroundStyle(Palette.orange)
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.4)
                .scaleEffect(1 + 0.05 * sin(.pi * Ease.p(st.local, Beats.statDone - 0.05, 0.3)), anchor: .leading)
            Text(v.label)
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(Palette.ink)
                .opacity(Ease.p(st.local, 0.4, 0.3))
            if !v.items.isEmpty {
                HStack(spacing: 16) {
                    ForEach(Array(v.items.enumerated()), id: \.offset) { i, it in
                        Text(it.text)
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(Palette.ink.opacity(0.8))
                            .padding(.horizontal, 22).padding(.vertical, 12)
                            .background(Capsule().fill(Palette.cream))
                            .overlay(Capsule().stroke(Palette.line, lineWidth: 2))
                            .opacity(appear(i))
                            .offset(y: 20 * (1 - Ease.outCubic(appear(i))))
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    // 两列对照（可划掉左列）
    private var compare: some View {
        VStack(spacing: 18) {
            HStack {
                Text(v.leftTitle).font(.system(size: 34, weight: .heavy)).foregroundStyle(Palette.gray)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 50, height: 1)
                Text(v.rightTitle).font(.system(size: 34, weight: .heavy)).foregroundStyle(Palette.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(v.items.enumerated()), id: \.offset) { i, it in
                let p = appear(i)
                let strike = v.strike ? Ease.outCubic(Ease.p(st.local, cue(i) + 0.45, 0.35)) : 0
                HStack(alignment: .center) {
                    Text(it.left)
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundStyle(Palette.gray)
                        .lineLimit(2).minimumScaleFactor(0.6)
                        .fixedSize(horizontal: false, vertical: true)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in
                                Rectangle().fill(Palette.orange).frame(width: g.size.width * strike, height: 5)
                                    .position(x: g.size.width * strike / 2, y: g.size.height / 2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(Palette.orange)
                        .frame(width: 50)
                    Text(it.right)
                        .font(.system(size: 46, weight: .heavy))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(2).minimumScaleFactor(0.6)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 22).padding(.horizontal, 24)
                .background(RoundedRectangle(cornerRadius: 20).fill(Palette.cream.opacity(0.7)))
                .opacity(p)
                .offset(y: 30 * (1 - Ease.outCubic(p)))
            }
        }
    }

    // 勾选矩阵
    private var checklist: some View {
        VStack(spacing: 14) {
            HStack {
                Spacer()
                ForEach(v.columns, id: \.self) { c in
                    Text(c).font(.system(size: 32, weight: .heavy)).foregroundStyle(Palette.gray)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(width: 170)
                }
            }
            ForEach(Array(v.items.enumerated()), id: \.offset) { i, it in
                let p = appear(i)
                HStack {
                    Text(it.text)
                        .font(.system(size: 44, weight: .bold))
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 10)
                    ForEach(Array(v.columns.indices), id: \.self) { k in
                        let yes = k < it.marks.count ? it.marks[k] : false
                        let mp = Ease.outBack(Ease.p(st.local, cue(i) + 0.15 + Double(k) * 0.12, 0.3))
                        Image(systemName: yes ? "checkmark" : "xmark")
                            .font(.system(size: 34, weight: .black))
                            .foregroundStyle(.white)
                            .frame(width: 66, height: 66)
                            .background(Circle().fill(yes ? Palette.green : Palette.gray.opacity(0.45)))
                            .scaleEffect(mp)
                            .frame(width: 170)
                    }
                }
                .padding(.vertical, 16).padding(.horizontal, 20)
                .background(RoundedRectangle(cornerRadius: 18).fill(i % 2 == 0 ? Palette.cream.opacity(0.7) : .clear))
                .opacity(p)
            }
        }
    }

    // 步骤流程
    private var steps: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(v.items.enumerated()), id: \.offset) { i, it in
                let p = appear(i)
                let isLast = i == v.items.count - 1
                let lineP = isLast ? 0 : Ease.p(st.local, cue(i) + 0.2, max(0.3, cue(i + 1) - cue(i) - 0.2))
                HStack(alignment: .top, spacing: 26) {
                    VStack(spacing: 0) {
                        Text("\(i + 1)")
                            .font(.system(size: 42, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(width: 84, height: 84)
                            .background(Circle().fill(p > 0 ? Palette.orange : Palette.gray.opacity(0.3)))
                            .scaleEffect(0.6 + 0.4 * Ease.outBack(p))
                        if !isLast {
                            ZStack(alignment: .top) {
                                Rectangle().fill(Palette.line).frame(width: 6)
                                Rectangle().fill(Palette.orange).frame(width: 6, height: 84 * lineP)
                            }
                            .frame(height: 84)
                        }
                    }
                    Text(it.text)
                        .font(.system(size: 52, weight: .heavy))
                        .foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10)
                        .opacity(p)
                        .offset(x: 30 * (1 - Ease.outCubic(p)))
                }
            }
        }
    }

    // 横向柱状对比
    private var bars: some View {
        let maxV = max(v.items.map(\.value).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 30) {
            ForEach(Array(v.items.enumerated()), id: \.offset) { i, it in
                let p = Ease.outCubic(Ease.p(st.local, cue(i), 0.7))
                let full = (size.width - pad * 2 - 88) * CGFloat(it.value / maxV)
                VStack(alignment: .leading, spacing: 10) {
                    Text(it.text).font(.system(size: 34, weight: .bold)).foregroundStyle(Palette.ink)
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(i == 0 ? Palette.orange : Palette.blue.opacity(0.75))
                            .frame(width: max(12, full * 0.78 * CGFloat(p)), height: 52)
                        Text(Self.format(it.value * p))
                            .font(.system(size: 34, weight: .black, design: .rounded))
                            .foregroundStyle(Palette.ink)
                            .monospacedDigit()
                    }
                }
                .opacity(Ease.clamp(p * 3))
            }
        }
    }

    // 真实页面推近 + 高亮框 + 标注
    /// 开场：真实仓库页面占满卡片，从顶部开始缓慢向下滚动，像在浏览网页
    private var pageHero: some View {
        let cardW = size.width - pad * 2
        let cardH: CGFloat = 960
        let prog = Ease.inOut(Ease.clamp(st.local / max(st.sceneDur, 1)))
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 8) { ForEach(0..<3, id: \.self) { i in Circle().fill([Palette.orange, Palette.yellow, Palette.green][i].opacity(0.8)).frame(width: 16, height: 16) } }
                Spacer()
            }
            .padding(.horizontal, 28).padding(.vertical, 20)
            .background(Color(white: 0.965))
            ZStack(alignment: .topLeading) {
                Color.white
                if let page = ctx.page {
                    let zoom = 1.06 - 0.06 * CGFloat(Ease.outCubic(Ease.clamp(st.local / 0.8)))
                    let k = cardW / page.pixelSize.width * zoom
                    let maxScroll = max(0, page.pixelSize.height * k - cardH)
                    let scroll = min(maxScroll, 320 * CGFloat(prog))
                    Image(nsImage: page.image)
                        .resizable()
                        .frame(width: page.pixelSize.width * k, height: page.pixelSize.height * k)
                        .offset(x: -(page.pixelSize.width * k - cardW) / 2, y: -scroll)
                        .frame(width: cardW, height: cardH, alignment: .topLeading)
                        .clipped()
                }
                callouts.frame(width: cardW, height: cardH, alignment: .bottomLeading)
            }
            .frame(width: cardW, height: cardH)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 34))
    }

    private var pageZoom: some View {
        let cardW = size.width - pad * 2
        let cardH: CGFloat = 900
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 8) { ForEach(0..<3, id: \.self) { i in Circle().fill([Palette.orange, Palette.yellow, Palette.green][i].opacity(0.8)).frame(width: 16, height: 16) } }
                Spacer()
                Text(v.title).font(.system(size: 28, weight: .heavy)).foregroundStyle(Palette.orange).lineLimit(1)
            }
            .padding(.horizontal, 28).padding(.vertical, 20)
            .background(Color(white: 0.965))
            ZStack(alignment: .topLeading) {
                Color.white
                if let page = ctx.page {
                    let anchor = FrameContext.anchor(v.focus, in: page)
                    let focusY = anchor?.y ?? 0
                    let focusH = (anchor?.h ?? 120) + 300
                    let zoom = 1.0 + 0.16 * CGFloat(Ease.inOut(Ease.clamp(st.local / max(st.sceneDur, 1))))
                    let k = cardW / page.pixelSize.width * zoom
                    let topInCard: CGFloat = 170
                    Image(nsImage: page.image)
                        .resizable()
                        .frame(width: page.pixelSize.width * k, height: page.pixelSize.height * k)
                        .offset(x: -(page.pixelSize.width * k - cardW) / 2, y: topInCard - focusY * k)
                        .frame(width: cardW, height: cardH, alignment: .topLeading)
                        .clipped()
                    // 高亮框：说到第一条标注时画出来
                    let hp = Ease.outCubic(Ease.p(st.local, max(0.3, cue(0) - 0.2), 0.5))
                    RoundedRectangle(cornerRadius: 18)
                        .trim(from: 0, to: hp)
                        .stroke(Palette.orange, lineWidth: 7)
                        .background(RoundedRectangle(cornerRadius: 18).fill(Palette.yellow.opacity(0.16 * hp)))
                        .frame(width: cardW - 40, height: min(cardH - topInCard + 40, focusH * k))
                        .offset(x: 20, y: topInCard - 24)
                }
                callouts
                    .frame(width: cardW, height: cardH, alignment: .bottomLeading)
            }
            .frame(width: cardW, height: cardH)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 34))
    }

    // 重点卡片：大结论 + 补充 + 关键词
    private var keypoint: some View {
        let p = Ease.outCubic(Ease.p(st.local, 0.15, 0.5))
        let under = Ease.inOut(Ease.p(st.local, 0.5, 0.9))
        return VStack(alignment: .leading, spacing: 30) {
            Text(Narration.sections[scene.section])
                .font(.system(size: 30, weight: .heavy))
                .foregroundStyle(.white)
                .padding(.horizontal, 22).padding(.vertical, 10)
                .background(Capsule().fill(Palette.orange))
            Text(v.title)
                .font(.system(size: 88, weight: .black))
                .foregroundStyle(Palette.ink)
                .lineSpacing(8)
                .lineLimit(3).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .background(alignment: .bottomLeading) {
                    GeometryReader { g in
                        Rectangle().fill(Palette.yellow.opacity(0.75))
                            .frame(width: g.size.width * under, height: 22)
                            .position(x: g.size.width * under / 2, y: g.size.height - 10)
                    }
                }
                .opacity(p).offset(y: 24 * (1 - p))
            if !v.label.isEmpty {
                Text(v.label)
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(Palette.ink.opacity(0.75))
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(Ease.p(st.local, 0.6, 0.4))
            }
            if !v.items.isEmpty {
                HStack(spacing: 16) {
                    ForEach(Array(v.items.enumerated()), id: \.offset) { i, it in
                        let ap = Ease.outBack(appear(i))
                        Text(it.text)
                            .font(.system(size: 38, weight: .bold))
                            .foregroundStyle(Palette.ink)
                            .fixedSize()
                            .padding(.horizontal, 26).padding(.vertical, 16)
                            .background(Capsule().fill(Palette.cream))
                            .overlay(Capsule().stroke(Palette.orange.opacity(0.6), lineWidth: 3))
                            .scaleEffect(0.7 + 0.3 * ap)
                            .opacity(Ease.clamp(ap * 2))
                    }
                }
            }
        }
        .padding(.vertical, 20)
    }

    // Claude 画的插画：一层层随旁白出现，整体缓慢推近，每层轻微浮动
    private var illustration: some View {
        let side: CGFloat = 860
        let zoom = 1.0 + 0.05 * CGFloat(Ease.clamp(st.local / max(st.sceneDur, 1)))
        return ZStack {
            RoundedRectangle(cornerRadius: 28).fill(Palette.cream.opacity(0.8))
            ForEach(Array(scene.illustration.enumerated()), id: \.offset) { i, img in
                let start = i < st.layerCues.count ? st.layerCues[i] : 0.1 + Double(i) * 0.6
                let lp = Ease.p(st.local, start, 0.45)
                let pop = Ease.outBack(lp)
                let float = i == 0 ? 0 : CGFloat(sin((st.local - start) * 2.2 + Double(i))) * 5 * CGFloat(lp)
                Image(nsImage: img)
                    .resizable()
                    .frame(width: side, height: side)
                    .scaleEffect(i == 0 ? 0.96 + 0.04 * pop : 0.82 + 0.18 * pop)
                    .offset(y: (i == 0 ? 0 : 36 * (1 - CGFloat(Ease.outCubic(lp)))) + float)
                    .opacity(Ease.clamp(lp * 2.2))
            }
        }
        .frame(width: side, height: side)
        .scaleEffect(zoom)
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .frame(maxWidth: .infinity)
    }

    // README 截图：放在浏览器框里缓慢推近 + 标注
    private var shotView: some View {
        let cardW = size.width - pad * 2
        let cardH: CGFloat = 900
        let img = (0..<ctx.shots.count).contains(v.shot) ? ctx.shots[v.shot] : nil
        let zoom = 1.0 + 0.10 * CGFloat(Ease.inOut(Ease.clamp(st.local / max(st.sceneDur, 1))))
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 8) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Palette.gray.opacity(0.35)).frame(width: 16, height: 16) } }
                Text("README · \(ctx.entry.repo.name)")
                    .font(.system(size: 26, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.gray).lineLimit(1)
                Spacer()
                Text(v.title).font(.system(size: 28, weight: .heavy)).foregroundStyle(Palette.orange).lineLimit(1)
            }
            .padding(.horizontal, 28).padding(.vertical, 20)
            .background(Color(white: 0.965))
            ZStack(alignment: .bottomLeading) {
                Color.white
                if let img {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: cardW - 40, height: cardH - 40)
                        .scaleEffect(zoom)
                        .frame(width: cardW, height: cardH)
                }
                callouts
            }
            .frame(width: cardW, height: cardH)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 34))
    }

    private var callouts: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(v.items.enumerated()), id: \.offset) { i, it in
                let p = Ease.outBack(appear(i, 0.35))
                HStack(spacing: 14) {
                    Text("\(i + 1)")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(Palette.orange))
                    Text(it.text)
                        .font(.system(size: 38, weight: .heavy))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.leading, 14).padding(.trailing, 28).padding(.vertical, 12)
                .background(Capsule().fill(.white).shadow(color: .black.opacity(0.18), radius: 16, y: 6))
                .scaleEffect(0.7 + 0.3 * p, anchor: .leading)
                .opacity(Ease.clamp(p * 2))
            }
        }
        .padding(28)
    }

    // MARK: 字幕

    private var subtitle: some View {
        let pop = Ease.outBack(Ease.p(st.lineLocal, 0, 0.16))
        return Text(highlighted(st.line))
            .font(.system(size: 56, weight: .heavy))
            .foregroundStyle(Palette.ink)
            .multilineTextAlignment(.center)
            .lineLimit(2).minimumScaleFactor(0.7)
            .padding(.horizontal, 30).padding(.vertical, 22)
            .frame(maxWidth: .infinity, minHeight: 150)
            .background(RoundedRectangle(cornerRadius: 26).fill(.white.opacity(0.95))
                .shadow(color: .black.opacity(0.08), radius: 16, y: 6))
            .scaleEffect(st.line.isEmpty ? 1 : 0.95 + 0.05 * pop)
            .opacity(st.line.isEmpty || st.endCard.map { $0 > 0 } == true ? 0 : 1)
    }

    private func highlighted(_ line: String) -> AttributedString {
        var a = AttributedString(line)
        for kw in (scene.visual.items.map(\.at) + scene.visual.layers.map(\.at)) where kw.count >= 2 {
            var from = a.startIndex
            while let r = a[from...].range(of: kw) {
                a[r].foregroundColor = Palette.orange
                a[r].backgroundColor = Palette.yellow.opacity(0.4)
                from = r.upperBound
            }
        }
        return a
    }

    private var footer: some View {
        HStack {
            Text("★ \(ctx.entry.repo.stars) · Fork \(ctx.entry.repo.forks)")
            Spacer()
        }
        .font(.system(size: 26, weight: .semibold, design: .monospaced))
        .foregroundStyle(Palette.gray)
    }

    // MARK: 结尾关注卡

    private func endCard(_ e: Double) -> some View {
        let p = Ease.outCubic(Ease.p(e, 0, 0.45))
        return VStack(spacing: 30) {
            Image(systemName: "star.fill")
                .font(.system(size: 66, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 150, height: 150)
                .background(Circle().fill(Palette.orange))
                .overlay(Circle().stroke(.white, lineWidth: 8))
            .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
            Text("每天看懂一个 GitHub 热门项目")
                .font(.system(size: 44, weight: .heavy))
                .foregroundStyle(Palette.ink)
            HStack(spacing: 20) {
                ForEach(Array(["点赞", "收藏", "关注"].enumerated()), id: \.offset) { i, label in
                    let bp = Ease.outBack(Ease.p(e, 0.3 + Double(i) * 0.15, 0.35))
                    Text(label)
                        .font(.system(size: 38, weight: .heavy))
                        .foregroundStyle(i == 2 ? .white : Palette.ink)
                        .padding(.horizontal, 44).padding(.vertical, 18)
                        .background(Capsule().fill(i == 2 ? Palette.orange : Palette.cream))
                        .overlay(Capsule().stroke(Palette.line, lineWidth: i == 2 ? 0 : 2))
                        .scaleEffect(bp)
                }
            }
        }
        .padding(.vertical, 56)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 40).fill(.white).shadow(color: .black.opacity(0.15), radius: 40, y: -6))
        .padding(.horizontal, 40)
        .frame(width: size.width, height: size.height, alignment: .bottom)
        .offset(y: 700 * (1 - p) - 120)
    }

    // MARK: 工具

    private func countUp(_ text: String, _ p: Double) -> String {
        guard p < 1, let r = text.range(of: #"[\d,]+(\.\d+)?"#, options: .regularExpression) else { return text }
        let raw = text[r].replacingOccurrences(of: ",", with: "")
        guard let target = Double(raw) else { return text }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = text[r].contains(",")
        f.maximumFractionDigits = raw.contains(".") ? 1 : 0
        f.minimumFractionDigits = raw.contains(".") ? 1 : 0
        return text.replacingCharacters(in: r, with: f.string(from: NSNumber(value: target * p)) ?? raw)
    }

    static func format(_ x: Double) -> String {
        if x >= 10000 { return String(format: "%.1f万", x / 10000) }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = x < 10 ? 1 : 0
        return f.string(from: NSNumber(value: x)) ?? "\(Int(x))"
    }
}

/// 场景切换：信息图卡片从下方浮入
struct Enter: ViewModifier {
    let local: Double
    func body(content: Content) -> some View {
        let p = Ease.outCubic(Ease.p(local, 0, 0.4))
        return content
            .offset(y: 70 * (1 - p))
            .scaleEffect(0.97 + 0.03 * p)
            .opacity(Ease.clamp(p * 2))
    }
}
