import Foundation

enum ClaudeError: LocalizedError {
    case notFound
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return tr("没找到 claude 命令行工具。请在终端运行 `claude` 并登录 Claude 订阅账号后再试。",
                      "Claude Code was not found. Run `claude` in Terminal and sign in to a Claude subscription, then try again.")
        case .failed(let msg):
            return msg
        }
    }
}

struct ClaudeResult {
    var text: String
    var structured: Data?
    var sessionId: String?
}

/// 通过本机的 Claude Code 命令行（claude -p）调用 Claude。
/// 它使用你已登录的 Claude Pro 订阅额度，不需要 API Key，也不会产生额外费用。
enum ClaudeRunner {
    static let timeout: TimeInterval = 300

    static func findClaude() -> String? { Shell.find("claude") }

    static func run(prompt: String, args: [String], timeout: TimeInterval = ClaudeRunner.timeout) async throws -> ClaudeResult {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do { cont.resume(returning: try runSync(prompt: prompt, args: args, timeout: timeout)) }
                catch { cont.resume(throwing: error) }
            }
        }
    }

    private static func runSync(prompt: String, args: [String], timeout: TimeInterval) throws -> ClaudeResult {
        guard let path = findClaude() else { throw ClaudeError.notFound }
        let home = NSHomeDirectory()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["-p", "--output-format", "json", "--strict-mcp-config"] + args
        var env = ProcessInfo.processInfo.environment
        // 去掉 API Key，确保走 Pro 订阅而不是按量计费的 API
        for key in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDECODE", "CLAUDE_CODE_ENTRYPOINT"] {
            env.removeValue(forKey: key)
        }
        env["PATH"] = "\(home)/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        p.currentDirectoryURL = Paths.workspace

        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = errPipe
        try p.run()

        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if p.isRunning { p.terminate() }
        }

        inPipe.fileHandleForWriting.write(Data(prompt.utf8))
        try? inPipe.fileHandleForWriting.close()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        p.waitUntilExit()

        guard let obj = try? JSONSerialization.jsonObject(with: outData) as? [String: Any] else {
            let msg = String(decoding: errData.isEmpty ? outData : errData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if p.terminationReason == .uncaughtSignal { throw ClaudeError.failed(tr("Claude 超时未响应，请重试", "Claude timed out. Please try again.")) }
            throw ClaudeError.failed(msg.isEmpty ? tr("claude 运行失败（退出码 \(p.terminationStatus)）", "claude failed (exit code \(p.terminationStatus))") : String(msg.prefix(800)))
        }
        let text = obj["result"] as? String ?? ""
        if (obj["is_error"] as? Bool) == true {
            throw ClaudeError.failed(text.isEmpty ? tr("Claude 返回了错误（可能是额度用完或未登录）", "Claude returned an error (usage limit reached or not signed in)") : text)
        }
        var structured: Data?
        if let so = obj["structured_output"], !(so is NSNull) {
            structured = try? JSONSerialization.data(withJSONObject: so)
        }
        return ClaudeResult(text: text, structured: structured, sessionId: obj["session_id"] as? String)
    }
}
