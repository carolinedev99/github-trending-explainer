import Foundation

/// 本地合成的背景音乐和音效（免费、无版权问题）。
/// 如果 ~/Movies/GitHub Trending Videos/Background Music/ 里有你自己放的音乐，会优先用你的。
enum AudioSynth {
    static let rate = 44100

    // MARK: 背景音乐：轻快的 I–V–vi–IV 和弦进行 + 拨弦琶音 + 轻鼓

    static func musicBed(duration: Double, to url: URL) throws {
        let n = Int(duration * Double(rate))
        var buf = [Float](repeating: 0, count: n)
        let bpm = 104.0
        let beat = 60.0 / bpm
        let bar = beat * 4
        // F 大调：F – C – Dm – Bb（明亮、积极）
        let chords: [[Double]] = [[53, 57, 60], [48, 52, 55], [50, 53, 57], [46, 50, 53]]
        func hz(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

        // 柔和的铺底
        for i in 0..<n {
            let t = Double(i) / Double(rate)
            let barIdx = Int(t / bar)
            let tb = t - Double(barIdx) * bar
            let chord = chords[barIdx % chords.count]
            let env = min(1, tb / 0.4) * min(1, (bar - tb) / 0.3)
            var v = 0.0
            for note in chord {
                let f = hz(note + 12)
                v += sin(2 * .pi * f * t) + 0.5 * sin(2 * .pi * f * 1.003 * t) + 0.25 * sin(2 * .pi * f * 2 * t)
            }
            buf[i] += Float(v * env * 0.035)
        }
        // 八分音符拨弦琶音
        let step = beat / 2
        var k = 0
        while Double(k) * step < duration {
            let t0 = Double(k) * step
            let chord = chords[Int(t0 / bar) % chords.count]
            let pattern = [0, 1, 2, 1, 2, 0, 1, 2]
            let note = chord[pattern[k % 8]] + 24 + (k % 8 >= 6 ? 12 : 0)
            addTone(&buf, at: t0, freq: hz(note), dur: 0.45, decay: 7, amp: 0.07, harmonics: [1, 0.35, 0.12])
            k += 1
        }
        // 轻鼓：1、3 拍底鼓，反拍踩镲
        var b = 0
        while Double(b) * beat < duration {
            let t0 = Double(b) * beat
            if b % 2 == 0 { addKick(&buf, at: t0, amp: 0.22) }
            addHat(&buf, at: t0 + beat / 2, amp: 0.035, seed: b)
            b += 1
        }
        fade(&buf, inSec: 1.0, outSec: 2.0)
        try writeWAV(buf, to: url)
    }

    // MARK: 音效轨：换场“嗖”、弹出“啵”、数字“叮”

    enum Cue { case whoosh(Double), pop(Double), ding(Double) }

    static func effects(_ cues: [Cue], duration: Double, to url: URL) throws {
        var buf = [Float](repeating: 0, count: Int(duration * Double(rate)))
        for c in cues {
            switch c {
            case .whoosh(let t): addWhoosh(&buf, at: t)
            case .pop(let t): addSweep(&buf, at: t, from: 520, to: 1100, dur: 0.07, amp: 0.25)
            case .ding(let t):
                addTone(&buf, at: t, freq: 1318.5, dur: 0.9, decay: 5, amp: 0.16, harmonics: [1, 0.3])
                addTone(&buf, at: t + 0.09, freq: 1975.5, dur: 0.9, decay: 5, amp: 0.12, harmonics: [1, 0.3])
            }
        }
        try writeWAV(buf, to: url)
    }

    // MARK: - 基础合成

    private static func addTone(_ buf: inout [Float], at t0: Double, freq: Double, dur: Double,
                                decay: Double, amp: Double, harmonics: [Double]) {
        let start = Int(t0 * Double(rate)), len = Int(dur * Double(rate))
        for j in 0..<len where start + j < buf.count {
            let t = Double(j) / Double(rate)
            var v = 0.0
            for (h, a) in harmonics.enumerated() { v += a * sin(2 * .pi * freq * Double(h + 1) * t) }
            let env = exp(-decay * t) * min(1, t / 0.004)
            buf[start + j] += Float(v * env * amp)
        }
    }

    private static func addSweep(_ buf: inout [Float], at t0: Double, from f0: Double, to f1: Double, dur: Double, amp: Double) {
        let start = Int(t0 * Double(rate)), len = Int(dur * Double(rate))
        var phase = 0.0
        for j in 0..<len where start + j < buf.count {
            let p = Double(j) / Double(len)
            phase += 2 * .pi * (f0 + (f1 - f0) * p) / Double(rate)
            buf[start + j] += Float(sin(phase) * amp * sin(.pi * p))
        }
    }

    private static func addKick(_ buf: inout [Float], at t0: Double, amp: Double) {
        let start = Int(t0 * Double(rate)), len = Int(0.25 * Double(rate))
        var phase = 0.0
        for j in 0..<len where start + j < buf.count {
            let t = Double(j) / Double(rate)
            phase += 2 * .pi * (50 + 90 * exp(-t * 30)) / Double(rate)
            buf[start + j] += Float(sin(phase) * exp(-t * 14) * amp)
        }
    }

    private static func addHat(_ buf: inout [Float], at t0: Double, amp: Double, seed: Int) {
        var g = SplitMix(seed: UInt64(seed + 1))
        let start = Int(t0 * Double(rate)), len = Int(0.05 * Double(rate))
        var prev: Float = 0
        for j in 0..<len where start + j < buf.count {
            let noise = Float(g.next())
            let hp = noise - prev            // 简单高通，让它更“嚓”
            prev = noise
            buf[start + j] += hp * Float(exp(-Double(j) / Double(rate) * 70) * amp)
        }
    }

    private static func addWhoosh(_ buf: inout [Float], at t0: Double) {
        var g = SplitMix(seed: UInt64(t0 * 1000) + 7)
        let dur = 0.38
        let start = Int(max(0, t0 - 0.12) * Double(rate)), len = Int(dur * Double(rate))
        var lp: Double = 0
        for j in 0..<len where start + j < buf.count {
            let p = Double(j) / Double(len)
            let cutoff = 0.02 + 0.25 * sin(.pi * p)       // 滤波器扫频
            lp += cutoff * (g.next() - lp)
            buf[start + j] += Float(lp * pow(sin(.pi * p), 2) * 0.9)
        }
    }

    private static func fade(_ buf: inout [Float], inSec: Double, outSec: Double) {
        let fi = Int(inSec * Double(rate)), fo = Int(outSec * Double(rate))
        for i in 0..<min(fi, buf.count) { buf[i] *= Float(i) / Float(fi) }
        for i in 0..<min(fo, buf.count) { buf[buf.count - 1 - i] *= Float(i) / Float(fo) }
    }

    static func writeWAV(_ samples: [Float], to url: URL) throws {
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(bytes)
        var pcm = [Int16](repeating: 0, count: samples.count)
        for i in 0..<samples.count { pcm[i] = Int16(max(-1, min(1, samples[i])) * 32000) }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }
}

struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {   // -1 ... 1
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return Double(z % 2_000_001) / 1_000_000 - 1
    }
}
