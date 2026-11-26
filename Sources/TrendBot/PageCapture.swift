import AppKit
import WebKit

/// 用离屏浏览器打开真实的 GitHub 仓库页面（手机版布局），截一张长图，
/// 并记下 README 里各个标题在图中的位置，供视频“镜头推近 + 标注”使用。
struct PageShot {
    struct Anchor: Codable, Hashable { var text: String; var y: CGFloat; var h: CGFloat }
    var image: NSImage
    var pixelSize: CGSize
    var anchors: [Anchor]          // 像素坐标
}

@MainActor
final class PageCapture: NSObject, WKNavigationDelegate {
    static let cssWidth: CGFloat = 430
    static let scale: CGFloat = 2.5
    static let maxHeight: CGFloat = 4000

    private var window: NSWindow?
    private var web: WKWebView?
    private var loaded: CheckedContinuation<Void, Never>?

    static func capture(_ repo: TrendingRepo) async -> PageShot? {
        let c = PageCapture()
        defer { c.window?.close() }
        return await c.run(URL(string: "https://github.com/\(repo.fullName)")!)
    }

    private func run(_ url: URL) async -> PageShot? {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()      // 不带任何登录状态
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: Self.cssWidth, height: 900), configuration: cfg)
        web.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        web.navigationDelegate = self
        let win = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: Self.cssWidth, height: 900),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false   // 由 Swift 管理内存，避免 close() 时重复释放
        win.contentView = web
        win.orderBack(nil)
        window = win
        self.web = web

        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loaded = c
            web.load(URLRequest(url: url, timeoutInterval: 30))
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.finishLoad() }
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)

        // 去掉登录提示条等干扰元素，量出页面高度和标题位置
        let js = """
        (() => {
          document.querySelectorAll('.js-header-wrapper, .HeaderMktg, header.Header, .flash-full, [data-testid="signup-prompt"], .signup-prompt-bg, footer, cookie-consent-banner').forEach(e => e.remove());
          window.scrollTo(0,0);
          const hs = [...document.querySelectorAll('article.markdown-body h1, article.markdown-body h2, article.markdown-body h3, .markdown-body .markdown-heading h1, .markdown-body .markdown-heading h2, .markdown-body .markdown-heading h3')];
          const seen = new Set();
          const anchors = hs.map(h => { const r = h.getBoundingClientRect(); return {text: h.innerText.trim().slice(0,60), y: r.top + scrollY, h: r.height}; })
            .filter(a => a.text && !seen.has(a.text) && seen.add(a.text));
          return JSON.stringify({height: document.documentElement.scrollHeight, anchors});
        })()
        """
        guard let raw = try? await web.evaluateJavaScript(js) as? String,
              let data = raw.data(using: .utf8),
              let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let height = min(CGFloat((info["height"] as? Double) ?? 900), Self.maxHeight)
        var anchors: [PageShot.Anchor] = []
        for a in (info["anchors"] as? [[String: Any]]) ?? [] {
            guard let t = a["text"] as? String, let y = a["y"] as? Double, let h = a["h"] as? Double, y + h < Double(height) else { continue }
            anchors.append(.init(text: t, y: CGFloat(y) * Self.scale, h: CGFloat(h) * Self.scale))
        }

        // 把浏览器拉长到整页高度再截图（让懒加载的图片也加载出来）
        web.frame = NSRect(x: 0, y: 0, width: Self.cssWidth, height: height)
        win.setContentSize(NSSize(width: Self.cssWidth, height: height))
        _ = try? await web.evaluateJavaScript("document.querySelectorAll('img[loading=lazy]').forEach(i=>i.loading='eager'); 1")
        try? await Task.sleep(nanoseconds: 2_500_000_000)

        let snap = WKSnapshotConfiguration()
        snap.rect = CGRect(x: 0, y: 0, width: Self.cssWidth, height: height)
        snap.snapshotWidth = NSNumber(value: Double(Self.cssWidth * Self.scale))
        snap.afterScreenUpdates = true
        guard let shot = try? await web.takeSnapshot(configuration: snap),
              let cg = shot.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        // 快照带 Retina 倍率，统一缩成 1 倍像素，省内存也方便按像素定位
        let px = CGSize(width: Self.cssWidth * Self.scale, height: height * Self.scale)
        guard let ctx = CGContext(data: nil, width: Int(px.width), height: Int(px.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(origin: .zero, size: px))
        guard let small = ctx.makeImage() else { return nil }
        let img = NSImage(cgImage: small, size: px)
        return PageShot(image: img, pixelSize: px, anchors: anchors)
    }

    private func finishLoad() {
        loaded?.resume()
        loaded = nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.finishLoad() }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finishLoad() }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.finishLoad() }
    }
}
