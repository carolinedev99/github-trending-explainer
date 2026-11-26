import Foundation
import SwiftUI
import AppKit

enum VoiceEngine {
    case edge(python: String)
    case say

    static let voices: [(id: String, label: String)] = [
        ("zh-CN-XiaoyiNeural", "晓伊 · 活泼女声"),
        ("zh-CN-YunxiNeural", "云希 · 阳光男声"),
        ("zh-CN-XiaoxiaoNeural", "晓晓 · 温暖女声"),
        ("zh-CN-YunyangNeural", "云扬 · 专业男声"),
    ]

    static func detect() -> VoiceEngine {
        // 用安装 edge-tts 的那个 Python 直接调它的库，才能拿到逐词时间戳
        if let exe = Shell.find("edge-tts"),
           let first = (try? String(contentsOfFile: exe, encoding: .utf8))?.split(separator: "\n").first,
           first.hasPrefix("#!") {
            let py = first.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if FileManager.default.isExecutableFile(atPath: py) { return .edge(python: py) }
        }
        return .say
    }

    var isEdge: Bool { if case .edge = self { return true } else { return false } }

    func label(voice: String) -> String {
        switch self {
        case .edge: return "Edge TTS · \(VoiceEngine.voices.first { $0.id == voice }?.label ?? voice)（免费，需联网）"
        case .say: return "macOS 自带 · 婷婷（离线）"
        }
    }
}

// MARK: - 时间轴

struct Phrase: Hashable { var text: String; var start: Double; var end: Double }   // 场景内时间

struct SceneTiming {
    var start: Double          // 全片时间
    var dur: Double
    var voiceAt: Double        // 场景内：配音开始
    var voiceDur: Double
    var phrases: [Phrase]
    var cues: [Double]         // 场景内：每个 item 出现的时间
    var layerCues: [Double]    // 场景内：每层插画出现的时间
    var audio: URL
}

struct Timeline {
    var scenes: [SceneTiming]
    var total: Double { (scenes.last.map { $0.start + $0.dur }) ?? 0 }

    func state(at t: Double) -> FrameState {
        let i = scenes.lastIndex { $0.start <= t } ?? 0
        let sc = scenes[i]
        let local = t - sc.start
        let p = sc.phrases.last { $0.start <= local }
        return FrameState(t: t, scene: i, local: local, sceneDur: sc.dur,
                          line: p.map { $0.text } ?? "", lineLocal: p.map { local - $0.start } ?? 0,
                          cues: sc.cues, layerCues: sc.layerCues, prevScene: i > 0 ? i - 1 : nil,
                          endCard: i == scenes.count - 1 ? max(0, local - (sc.voiceAt + sc.voiceDur + 0.3)) : nil)
    }
}

// MARK: - 全自动出片

@MainActor
enum VideoMaker {
    static let fps = 30
    /// 语速：+30% 听起来最自然；整体节奏靠压缩句间停顿来提速
    nonisolated static let rate = "+30%"

    static let outputDir: URL = {
        let fm = FileManager.default
        let movies = fm.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        let u = movies.appendingPathComponent("GitHub Trending Videos")
        // 旧版本的中文文件夹名：首次运行时整体改名过来
        let old = movies.appendingPathComponent("GitHub热榜视频")
        if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: u.path) {
            try? fm.moveItem(at: old, to: u)
            let oldMusic = u.appendingPathComponent("背景音乐")
            if fm.fileExists(atPath: oldMusic.path) {
                try? fm.moveItem(at: oldMusic, to: u.appendingPathComponent("Background Music"))
            }
        }
        try? fm.createDirectory(at: u.appendingPathComponent("Background Music"), withIntermediateDirectories: true)
        return u
    }()

    /// 检查依赖，缺什么直接告诉用户怎么装
    static func checkTools() throws -> (ffmpeg: String, ffprobe: String) {
        guard let ffmpeg = Shell.find("ffmpeg"), let ffprobe = Shell.find("ffprobe") else {
            throw ClaudeError.failed("没找到 ffmpeg（用来合成视频）。请在终端运行：brew install ffmpeg（免费），装好后再点生成。")
        }
        return (ffmpeg, ffprobe)
    }

    static func make(entry: RepoEntry, voice: String, model: String, progress: @escaping (String) -> Void) async throws -> URL {
        let (ffmpeg, ffprobe) = try checkTools()
        let sentences = Narration.sentences(for: entry)
        guard !sentences.isEmpty else { throw ClaudeError.failed("这个仓库还没有解读，先让 Claude 分析一下") }

        progress("正在拍摄 GitHub 页面、下载素材…")
        let readme = await TrendingScraper.fetchReadme(entry.repo.fullName, maxChars: 60000)   // 额度用完时为 nil，素材会自动少一些
        async let assetsTask = VideoAssets.fetch(entry.repo, readme: readme)
        let page = await PageCapture.capture(entry.repo)
        let assets = await assetsTask
        let base = page

        // 1. 分镜：Claude 设计画面（旁白文字不经过 Claude）
        let safeName = "\(DateKey.today())-\(entry.repo.fullName.replacingOccurrences(of: "/", with: "-"))"
        let clipSuffix = ProcessInfo.processInfo.environment["TRENDBOT_CLIP"] != nil ? "-片段" : ""
        let out = outputDir.appendingPathComponent("\(safeName)\(clipSuffix).mp4")
        let boardFile = out.deletingPathExtension().appendingPathExtension("storyboard.json")
        var board: Storyboard?
        var note = ""
        if let path = ProcessInfo.processInfo.environment["TRENDBOT_STORYBOARD"],
           let d = try? Data(contentsOf: URL(fileURLWithPath: path)) {
            board = try? JSONDecoder().decode(Storyboard.self, from: d)     // 调试用：复用分镜，不消耗额度
        } else {
            progress("Claude 正在设计画面（1~3 分钟）…")
            do {
                board = try await StoryboardMaker.design(entry, sentences: sentences, page: base,
                                                         shots: assets.readmeImages.count, readme: readme, model: model)
            } catch {
                note = "Claude 设计画面失败（\(error.localizedDescription)），已改用简化画面"
                progress(note)
            }
        }
        if let board {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try? enc.encode(board).write(to: boardFile)
        }
        progress("整理分镜、绘制插画…")
        let (scenes, fromClaude) = try StoryboardMaker.assemble(board, sentences: sentences, entry: entry,
                                                                page: base, shots: assets.readmeImages.count)

        let engine = VoiceEngine.detect()
        let size = CGSize(width: 1080, height: 1920)
        let work = Paths.base.appendingPathComponent("video-work/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        // 2. 每个场景整段配音，拿到逐词时间
        try ttsHelper.write(to: work.appendingPathComponent("tts_words.py"), atomically: true, encoding: .utf8)
        var voiced = [(URL, Double, [Word])?](repeating: nil, count: scenes.count)
        var done = 0
        let skipTTS = ProcessInfo.processInfo.environment["TRENDBOT_NOTTS"] != nil   // 调试：不配音，按字数估时长
        if skipTTS {
            for (i, sc) in scenes.enumerated() { voiced[i] = (work, Double(sc.narration.count) * 0.17, []) }
        } else {
        try await withThrowingTaskGroup(of: (Int, URL, Double, [Word]).self) { group in
            var next = 0
            func add() {
                guard next < scenes.count else { return }
                let i = next, text = scenes[i].narration
                next += 1
                group.addTask { try await tts(text, index: i, dir: work, engine: engine, voice: voice, ffmpeg: ffmpeg, ffprobe: ffprobe) }
            }
            for _ in 0..<4 { add() }
            while let (i, url, dur, words) = try await group.next() {
                voiced[i] = (url, dur, words)
                done += 1
                progress("配音中 \(done)/\(scenes.count)…")
                add()
            }
        }
        }

        // 3. 时间轴：字幕、信息图每一项、插画每一层都对齐到旁白
        var timings: [SceneTiming] = []
        var t = 0.0
        for (i, sc) in scenes.enumerated() {
            let (url, dur, words) = voiced[i]!
            let pre = i == 0 ? 0.05 : (scenes[i - 1].section == sc.section ? 0.18 : 0.3)
            let clock = CharClock(text: sc.narration, words: words, duration: dur)
            let phrases = clock.phrases().map { Phrase(text: $0.text, start: $0.start + pre, end: $0.end + pre) }
            func cueTimes(_ ats: [String]) -> [Double] {
                var cues = ats.map { at in at.isEmpty ? Optional(pre + 0.05) : clock.time(of: at).map { $0 + pre } }
                for k in cues.indices where cues[k] == nil {   // 对不上的均匀分布
                    cues[k] = pre + 0.3 + dur * 0.75 * Double(k + 1) / Double(cues.count + 1)
                }
                return cues.map { $0! }
            }
            var sceneDur = pre + dur + 0.15
            if i == scenes.count - 1 { sceneDur += 2.4 }      // 结尾关注卡
            timings.append(SceneTiming(start: t, dur: sceneDur, voiceAt: pre, voiceDur: dur, phrases: phrases,
                                       cues: cueTimes(sc.visual.items.map(\.at)),
                                       layerCues: cueTimes(sc.visual.layers.map(\.at)), audio: url))
            t += sceneDur
        }
        let tl = Timeline(scenes: timings)

        // 调试用：只渲染每个场景中段的一张静帧，拼成联系表，不出完整视频
        if let preview = ProcessInfo.processInfo.environment["TRENDBOT_PREVIEW"] {
            let ctx = FrameContext(entry: entry, title: board?.title ?? entry.repo.name, scenes: scenes, timeline: tl,
                                   page: base, shots: assets.readmeImages)
            for (i, sc) in tl.scenes.enumerated() {
                let st = tl.state(at: sc.start + min(sc.dur - 0.2, max(sc.layerCues.max() ?? 0, sc.cues.max() ?? 0, sc.dur * 0.6) + 0.6))
                let r = ImageRenderer(content: VideoFrameView(ctx: ctx, st: st, size: size))
                r.scale = 0.4
                if let cg = r.cgImage {
                    try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                        .write(to: URL(fileURLWithPath: preview).appendingPathComponent(String(format: "f%02d.png", i)))
                }
            }
            let endR = ImageRenderer(content: VideoFrameView(ctx: ctx, st: tl.state(at: tl.total - 0.05), size: size))
            endR.scale = 0.4
            if let cg = endR.cgImage {
                try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: preview).appendingPathComponent("end.png"))
            }
            progress("预览：\(scenes.count) 个场景，\(fromClaude) 个来自 Claude，全长约 \(Int(tl.total)) 秒")
            return out
        }

        // 4. 声音
        progress("生成背景音乐和音效…")
        let audio = try await buildAudio(tl, scenes: scenes, dir: work, ffmpeg: ffmpeg)

        // 5. 逐帧渲染
        let ctx = FrameContext(entry: entry, title: board?.title ?? entry.repo.name, scenes: scenes, timeline: tl,
                               page: base, shots: assets.readmeImages)
        try await renderVideo(tl, size: size, audio: audio, out: out, ffmpeg: ffmpeg, progress: progress) { st in
            VideoFrameView(ctx: ctx, st: st, size: size)
        }

        // 6. 字幕和分镜说明
        var srt = "", n = 1
        for sc in tl.scenes {
            for p in sc.phrases {
                srt += "\(n)\n\(srtTime(sc.start + p.start)) --> \(srtTime(sc.start + p.end))\n\(p.text)\n\n"
                n += 1
            }
        }
        try srt.write(to: out.deletingPathExtension().appendingPathExtension("srt"), atomically: true, encoding: .utf8)
        var md = "# \(ctx.title)\n\n项目地址：\(entry.repo.url.absoluteString)\n配音：\(engine.label(voice: voice))\n"
        md += "旁白校验：与应用里的完整解读逐字一致（\(Narration.fullText(sentences).count) 字）\n"
        md += "画面：\(fromClaude)/\(scenes.count) 个场景由 Claude 设计\(note.isEmpty ? "" : "；" + note)\n\n## 分镜\n\n"
        for (i, s) in scenes.enumerated() {
            md += "### \(i + 1). \(Narration.sections[s.section]) · \(s.visual.type)\(s.visual.title.isEmpty ? "" : "：" + s.visual.title)\n\n> \(s.narration)\n\n"
        }
        try md.write(to: out.deletingPathExtension().appendingPathExtension("md"), atomically: true, encoding: .utf8)

        progress("完成：\(Int(tl.total.rounded())) 秒" + (note.isEmpty ? "" : "（\(note)）"))
        return out
    }

    // MARK: 配音

    struct Word: Hashable { var start: Double; var dur: Double; var text: String }

    static let ttsHelper = """
    import asyncio, json, sys, edge_tts
    voice, rate, txt, out = sys.argv[1:5]
    text = open(txt, encoding="utf-8").read()
    async def main():
        c = edge_tts.Communicate(text, voice, rate=rate, boundary="WordBoundary")
        words = []
        with open(out, "wb") as f:
            async for ch in c.stream():
                if ch["type"] == "audio":
                    f.write(ch["data"])
                elif ch["type"] == "WordBoundary":
                    words.append([ch["offset"] / 1e7, ch["duration"] / 1e7, ch["text"]])
        print(json.dumps(words, ensure_ascii=False))
    asyncio.run(main())
    """

    /// 句间/逗号停顿的上限（秒）。Edge 默认的停顿偏长，听起来一卡一卡的
    struct Pauses: Sendable {
        var sentence = 0.16
        var comma = 0.06
        static let natural = Pauses()
        static let tighter = Pauses(sentence: 0.10, comma: 0.03)
    }

    nonisolated static func tts(_ text: String, index: Int, dir: URL, engine: VoiceEngine, voice: String,
                                rate: String = VideoMaker.rate, pauses: Pauses? = .natural,
                                ffmpeg: String, ffprobe: String) async throws -> (Int, URL, Double, [Word]) {
        let base = dir.appendingPathComponent(String(format: "scene%02d", index))
        let txt = base.appendingPathExtension("txt")
        try text.write(to: txt, atomically: true, encoding: .utf8)
        var words: [Word] = []
        let audio: URL
        switch engine {
        case .edge(let python):
            audio = base.appendingPathExtension("mp3")
            let helper = dir.appendingPathComponent("tts_words.py")
            var lastError: Error?
            for _ in 0..<3 {   // 偶尔网络抖动，重试
                do {
                    let json = try await Shell.run(python, ["-I", helper.path, voice, rate, txt.path, audio.path])
                    if let arr = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[Any]] {
                        words = arr.compactMap { a in
                            guard a.count == 3, let s = a[0] as? Double, let d = a[1] as? Double, let w = a[2] as? String else { return nil }
                            return Word(start: s, dur: d, text: w)
                        }
                    }
                    lastError = nil
                    break
                } catch { lastError = error }
            }
            if let e = lastError { throw e }
        case .say:
            audio = base.appendingPathExtension("aiff")
            _ = try await Shell.run("/usr/bin/say", ["-v", "Tingting", "-r", "300", "-o", audio.path, "-f", txt.path])
        }
        let d = try await Shell.run(ffprobe, ["-v", "error", "-show_entries", "format=duration", "-of", "default=nw=1:nk=1", audio.path])
        let dur = Double(d.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 2
        if let pauses, !words.isEmpty {
            let (tight, newDur, newWords) = try await tighten(audio: audio, dur: dur, words: words, text: text,
                                                             pauses: pauses, out: base.appendingPathExtension("wav"), ffmpeg: ffmpeg)
            return (index, tight, newDur, newWords)
        }
        return (index, audio, dur, words)
    }

    /// 用逐词时间找出词与词之间的空白，把过长的停顿剪短，并同步修正每个词的时间
    nonisolated static func tighten(audio: URL, dur: Double, words: [Word], text: String, pauses: Pauses,
                                    out: URL, ffmpeg: String) async throws -> (URL, Double, [Word]) {
        // 找出每个词在原文中的位置，用来判断两个词之间是句号还是逗号
        let chars = Array(text)
        var spans: [Range<Int>?] = []
        var cursor = 0
        for w in words {
            let wc = Array(w.text)
            var found: Range<Int>?
            var i = cursor
            while !wc.isEmpty, i + wc.count <= chars.count {
                if Array(chars[i..<i + wc.count]) == wc { found = i..<i + wc.count; break }
                i += 1
            }
            spans.append(found)
            if let f = found { cursor = f.upperBound }
        }

        let lead = max(0, words[0].start - 0.03)
        let tailEnd = min(dur, (words.last.map { $0.start + $0.dur } ?? dur) + 0.12)
        var cuts: [(Double, Double)] = []
        for i in 0..<(words.count - 1) {
            let end = words[i].start + words[i].dur
            let next = words[i + 1].start
            var target = 0.09                     // 词与词之间（无标点）
            if let a = spans[i], let b = spans[i + 1], a.upperBound <= b.lowerBound {
                let between = String(chars[a.upperBound..<b.lowerBound])
                if between.contains(where: { "。！？!?；;…".contains($0) }) { target = pauses.sentence }
                else if between.contains(where: { "，、,：:—".contains($0) }) { target = pauses.comma }
            }
            let gap = next - end
            guard gap > target + 0.03 else { continue }
            // 多留一点上一个词的尾音，切口放在静音里
            let cutStart = end + max(0.045, target * 0.6)
            let cutEnd = next - max(0.015, target * 0.4)
            if cutEnd - cutStart > 0.02 { cuts.append((cutStart, cutEnd)) }
        }

        var keep: [(Double, Double)] = []
        var pos = lead
        for (a, b) in cuts {
            if a > pos { keep.append((pos, a)) }
            pos = b
        }
        if tailEnd > pos { keep.append((pos, tailEnd)) }
        // 按保留片段逐段裁剪再拼接（每个切口加 5ms 淡入淡出，避免爆音）
        var fc = "[0:a]aresample=24000,aformat=channel_layouts=mono,asplit=\(keep.count)"
            + keep.indices.map { "[c\($0)]" }.joined() + ";"
        for (i, k) in keep.enumerated() {
            let len = k.1 - k.0
            fc += String(format: "[c%d]atrim=start=%.4f:end=%.4f,asetpts=PTS-STARTPTS,afade=t=in:d=0.005,afade=t=out:st=%.4f:d=0.005[k%d];",
                         i, k.0, k.1, max(0, len - 0.005), i)
        }
        fc += keep.indices.map { "[k\($0)]" }.joined() + "concat=n=\(keep.count):v=0:a=1[o]"
        _ = try await Shell.run(ffmpeg, ["-y", "-loglevel", "error", "-i", audio.path,
                                         "-filter_complex", fc, "-map", "[o]", out.path])

        // 时间重映射：原时间 → 剪辑后时间
        func remap(_ t: Double) -> Double {
            var removed = lead
            for (a, b) in cuts {
                if t >= b { removed += b - a } else if t > a { removed += t - a }
            }
            return max(0, t - removed)
        }
        let newWords = words.map { Word(start: remap($0.start), dur: $0.dur, text: $0.text) }
        let newDur = keep.reduce(0) { $0 + ($1.1 - $1.0) }
        return (out, newDur, newWords)
    }

    // MARK: 声音合成

    private static func buildAudio(_ tl: Timeline, scenes: [VideoScene], dir: URL, ffmpeg: String) async throws -> URL {
        let total = tl.total
        let voice = dir.appendingPathComponent("voice.wav")
        var args = ["-y", "-loglevel", "error"]
        var filter = ""
        for (i, sc) in tl.scenes.enumerated() {
            args += ["-i", sc.audio.path]
            filter += "[\(i):a]aresample=44100,aformat=channel_layouts=mono,adelay=\(Int((sc.start + sc.voiceAt) * 1000)):all=1[a\(i)];"
        }
        filter += tl.scenes.indices.map { "[a\($0)]" }.joined()
        filter += "amix=inputs=\(tl.scenes.count):normalize=0:duration=longest,apad[v]"
        args += ["-filter_complex", filter, "-map", "[v]", "-t", String(format: "%.3f", total), voice.path]
        _ = try await Shell.run(ffmpeg, args)

        let userMusic = (try? FileManager.default.contentsOfDirectory(at: outputDir.appendingPathComponent("Background Music"),
                                                                       includingPropertiesForKeys: nil))?
            .filter { ["mp3", "m4a", "wav", "aac", "flac"].contains($0.pathExtension.lowercased()) }
            .randomElement()
        let music: URL
        if let m = userMusic { music = m } else {
            music = dir.appendingPathComponent("music.wav")
            try AudioSynth.musicBed(duration: total, to: music)
        }

        var cues: [AudioSynth.Cue] = []
        for (i, sc) in tl.scenes.enumerated() {
            // 换场景“嗖”一声；信息图每项、插画每层出现时轻轻“啵”；大数字落定“叮”
            if i > 0 { cues.append(.whoosh(sc.start)) }
            if scenes[i].visual.type == "stat" { cues.append(.ding(sc.start + Beats.statDone)) }
            for c in sc.cues { cues.append(.pop(sc.start + c)) }
            for c in sc.layerCues.dropFirst() { cues.append(.pop(sc.start + c)) }
        }
        if let last = tl.scenes.last { cues.append(.ding(last.start + last.voiceAt + last.voiceDur + 0.4)) }
        let sfx = dir.appendingPathComponent("sfx.wav")
        try AudioSynth.effects(cues, duration: total, to: sfx)

        let mixed = dir.appendingPathComponent("audio.m4a")
        let musicVol = userMusic == nil ? 0.8 : 0.2
        let T = String(format: "%.3f", total)
        let fmt = "aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo"
        let mixFilter = """
        [0:a]\(fmt),volume=1.6,asplit=2[v1][v2];\
        [1:a]\(fmt),atrim=0:\(T),afade=t=out:st=\(String(format: "%.3f", max(0, total - 2))):d=2,volume=\(musicVol)[m];\
        [m][v2]sidechaincompress=threshold=0.02:ratio=6:attack=15:release=450[md];\
        [2:a]\(fmt),volume=0.8[fx];\
        [v1][md][fx]amix=inputs=3:normalize=0:duration=first,alimiter=limit=0.95[out]
        """
        var margs = ["-y", "-loglevel", "error", "-i", voice.path]
        if userMusic != nil { margs += ["-stream_loop", "-1"] }
        margs += ["-i", music.path, "-i", sfx.path, "-filter_complex", mixFilter, "-map", "[out]",
                  "-t", T, "-c:a", "aac", "-b:a", "192k", mixed.path]
        _ = try await Shell.run(ffmpeg, margs)
        return mixed
    }

    // MARK: 渲染：SwiftUI 逐帧画 → 原始像素直接喂给 ffmpeg

    private static func renderVideo<V: View>(_ tl: Timeline, size: CGSize, audio: URL, out: URL, ffmpeg: String,
                                             progress: @escaping (String) -> Void,
                                             frame: (FrameState) -> V) async throws {
        let w = Int(size.width), h = Int(size.height)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-y", "-loglevel", "error",
                       "-f", "rawvideo", "-pix_fmt", "rgba", "-s", "\(w)x\(h)", "-r", "\(fps)", "-i", "-",
                       "-i", audio.path,
                       "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p",
                       "-c:a", "copy", "-shortest", "-movflags", "+faststart", out.path]
        let inPipe = Pipe()
        let errLog = out.deletingLastPathComponent().appendingPathComponent(".ffmpeg.log")
        FileManager.default.createFile(atPath: errLog.path, contents: nil)
        p.standardInput = inPipe
        p.standardOutput = FileHandle.nullDevice
        p.standardError = try FileHandle(forWritingTo: errLog)
        try p.run()

        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ClaudeError.failed("无法创建画布")
        }
        let writer = inPipe.fileHandleForWriting
        // 调试：TRENDBOT_CLIP=秒数，只渲染开头这几秒
        let clip = ProcessInfo.processInfo.environment["TRENDBOT_CLIP"].flatMap(Double.init) ?? tl.total
        let frames = Int((min(tl.total, clip) * Double(fps)).rounded(.up))
        var pending: Task<Void, Error>?
        let started = Date()
        for f in 0..<frames {
            let st = tl.state(at: Double(f) / Double(fps))
            let r = ImageRenderer(content: frame(st))
            r.scale = 1
            guard let cg = r.cgImage else { throw ClaudeError.failed("画面渲染失败") }
            ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            let data = Data(bytes: ctx.data!, count: w * h * 4)
            if let prev = pending { try await prev.value }
            pending = Task.detached { try writer.write(contentsOf: data) }
            if f % 15 == 0 {
                let pct = Double(f) / Double(frames)
                let eta = f > 30 ? Date().timeIntervalSince(started) / pct * (1 - pct) : 0
                progress("渲染动画 \(Int(pct * 100))%" + (eta > 0 ? "，约剩 \(Int(eta)) 秒" : ""))
            }
        }
        try await pending?.value
        try writer.close()
        progress("正在压制成片…")
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async { p.waitUntilExit(); c.resume() }
        }
        if p.terminationStatus != 0 {
            let log = (try? String(contentsOf: errLog, encoding: .utf8)) ?? ""
            throw ClaudeError.failed("ffmpeg 压制失败：\(log.suffix(400))")
        }
        try? FileManager.default.removeItem(at: errLog)
    }

    private static func srtTime(_ t: Double) -> String {
        let ms = Int((t * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }
}

// MARK: - 文字 ↔ 时间 对照

/// 用 TTS 返回的逐词时间，算出旁白里任意一个字是在第几秒读到的
struct CharClock {
    let text: [Character]
    let times: [Double]        // 每个字被读到的时间
    let wordStarts: Set<Int>   // 每个词第一个字的位置（字幕只在这些位置断开）
    let duration: Double

    init(text: String, words: [VideoMaker.Word], duration: Double) {
        self.text = Array(text)
        self.duration = duration
        var times = [Double](repeating: -1, count: self.text.count)
        var cursor = 0
        var starts = Set<Int>()
        for w in words {
            let wc = Array(w.text)
            guard !wc.isEmpty, cursor < self.text.count else { continue }
            var found: Int?
            var i = cursor
            while i + wc.count <= self.text.count {
                if Array(self.text[i..<i + wc.count]) == wc { found = i; break }
                i += 1
            }
            guard let at = found else { continue }
            for k in 0..<wc.count { times[at + k] = w.start + w.dur * Double(k) / Double(wc.count) }
            starts.insert(at)
            cursor = at + wc.count
        }
        if words.isEmpty {
            // 没有逐词时间（macOS 配音）时，按字数平均估算
            let chars = Array(text)
            let spoken = chars.indices.filter { !CharClock.isPunct(chars[$0]) }
            for (n, i) in spoken.enumerated() { times[i] = duration * Double(n) / Double(max(spoken.count, 1)) }
        }
        // 标点等没对上的字，沿用前一个字的时间
        var last = 0.0
        for i in times.indices { if times[i] < 0 { times[i] = last } else { last = times[i] } }
        self.times = times
        // 没有逐词信息时：任何非英文字母/数字中间的位置都可以断
        if starts.isEmpty {
            let chars = Array(text)
            for i in chars.indices where i == 0 || !(chars[i].isASCII && chars[i].isLetter && chars[i - 1].isASCII && chars[i - 1].isLetter) {
                starts.insert(i)
            }
        }
        self.wordStarts = starts
    }

    static func isPunct(_ c: Character) -> Bool { "，。！？；、：,.!?;:“”\"'（）() \n".contains(c) }

    func time(of phrase: String) -> Double? {
        let p = Array(phrase.trimmingCharacters(in: .whitespaces))
        guard !p.isEmpty, p.count <= text.count else { return nil }
        for len in stride(from: p.count, through: max(2, p.count / 2), by: -1) {
            let needle = Array(p.prefix(len))
            var i = 0
            while i + needle.count <= text.count {
                if Array(text[i..<i + needle.count]) == needle { return times[i] }
                i += 1
            }
        }
        return nil
    }

    /// 按标点切成字幕短语，太长的从中间附近的词边界再切
    func phrases(maxLen: Int = 15) -> [(text: String, start: Double, end: Double)] {
        var ranges: [Range<Int>] = []
        var s = 0
        for i in text.indices where Self.isPunct(text[i]) && "，。！？；、：,.!?;:\n".contains(text[i]) {
            if i > s { ranges.append(s..<i) }
            s = i + 1
        }
        if s < text.count { ranges.append(s..<text.count) }
        // 太短的并到下一句，太长的切开
        var merged: [Range<Int>] = []
        for r in ranges {
            if let last = merged.last, last.count + r.count <= 8 { merged[merged.count - 1] = last.lowerBound..<r.upperBound }
            else { merged.append(r) }
        }
        var out: [Range<Int>] = []
        for r in merged {
            if r.count <= maxLen { out.append(r); continue }
            let ideal = r.lowerBound + r.count / 2
            let mid = wordStarts.filter { $0 > r.lowerBound + 2 && $0 < r.upperBound - 2 }
                .min { abs($0 - ideal) < abs($1 - ideal) } ?? ideal
            out.append(r.lowerBound..<mid)
            out.append(mid..<r.upperBound)
        }
        return out.enumerated().map { k, r in
            let start = times[r.lowerBound]
            let end = k + 1 < out.count ? times[out[k + 1].lowerBound] : duration
            let str = String(text[r]).trimmingCharacters(in: .whitespaces)
            return (str, start, max(end, start + 0.3))
        }
    }
}
