import Foundation
import SwiftUI
import AppKit

// MARK: - 命令行工具

enum Shell {
    static func find(_ name: String) -> String? {
        let home = NSHomeDirectory()
        let dirs = ["\(home)/.local/bin", "/usr/local/bin", "/opt/homebrew/bin", "/usr/bin",
                    "\(home)/opt/anaconda3/bin", "\(home)/anaconda3/bin", "\(home)/miniconda3/bin",
                    "\(home)/.claude/local"]
        for d in dirs where FileManager.default.isExecutableFile(atPath: "\(d)/\(name)") { return "\(d)/\(name)" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "command -v \(name)"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let s = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.hasPrefix("/") ? s : nil
    }

    /// 在后台线程运行命令，返回 stdout；失败时抛出 stderr 末尾
    static func run(_ path: String, _ args: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments = args
                let out = Pipe(), err = Pipe()
                p.standardOutput = out
                p.standardError = err
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(throwing: error); return }
                var errData = Data()
                let g = DispatchGroup()
                g.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); g.leave() }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                g.wait()
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    cont.resume(returning: String(decoding: outData, as: UTF8.self))
                } else {
                    let msg = String(decoding: errData, as: UTF8.self).suffix(500)
                    cont.resume(throwing: ClaudeError.failed("\((path as NSString).lastPathComponent) 失败：\(msg)"))
                }
            }
        }
    }
}

