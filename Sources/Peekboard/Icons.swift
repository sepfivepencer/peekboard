import AppKit
import SwiftUI

/// 伪装成本机 Safari，减少 Google 登录和流媒体平台的拦截
enum SafariUA {
    static let value: String = {
        let plist = NSDictionary(contentsOfFile: "/Applications/Safari.app/Contents/Info.plist")
        let version = plist?["CFBundleShortVersionString"] as? String ?? "18.0"
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version) Safari/605.1.15"
    }()
}

extension URL {
    /// 判断"是不是同一个网站"用的键：主机名去掉 www.
    var siteKey: String {
        var h = (host ?? absoluteString).lowercased()
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }
}

/// 网站图标（favicon）和工作区自定义图标的缓存。图标存到磁盘，下次启动直接用。
@MainActor
final class IconStore: ObservableObject {
    @Published private(set) var icons: [String: NSImage] = [:]
    private var inFlight: Set<String> = []
    private var failed: Set<String> = []
    private var workspaceImages: [String: NSImage] = [:]

    init() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Storage.iconsDir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix("site-") {
            let key = String(f.deletingPathExtension().lastPathComponent.dropFirst("site-".count))
            if let img = NSImage(contentsOf: f) { icons[key] = img }
        }
    }

    func icon(for url: URL) -> NSImage? { icons[url.siteKey] }

    /// 还没有这个网站的图标时，去网站自己那里抓（页面声明的图标 → apple-touch-icon → favicon.ico）
    func ensure(_ url: URL) {
        let key = url.siteKey
        guard icons[key] == nil, !inFlight.contains(key), !failed.contains(key) else { return }
        fetch(key: key, candidates: [], page: url)
    }

    /// 实时网页加载完后，把页面里声明的图标地址交过来（比猜的准）
    func offer(_ candidates: [URL], for cardURL: URL) {
        let key = cardURL.siteKey
        guard icons[key] == nil, !inFlight.contains(key), !candidates.isEmpty else { return }
        fetch(key: key, candidates: candidates, page: nil)
    }

    private func fetch(key: String, candidates: [URL], page: URL?) {
        inFlight.insert(key)
        Task {
            let image = await IconFetcher.fetch(candidates: candidates, page: page)
            inFlight.remove(key)
            guard let image else { if page != nil { failed.insert(key) }; return }
            failed.remove(key)
            icons[key] = image
            if let png = image.pngData(maxSide: 128) {
                try? png.write(to: Storage.iconsDir.appendingPathComponent("site-\(key).png"), options: .atomic)
            }
        }
    }

    // MARK: 工作区自定义图标

    func workspaceImage(_ file: String) -> NSImage? {
        if let img = workspaceImages[file] { return img }
        let img = NSImage(contentsOf: Storage.iconsDir.appendingPathComponent(file))
        workspaceImages[file] = img
        return img
    }

    /// 把用户选的本地图片缩放成 128px 的 PNG 存进 App 自己的目录，返回文件名
    func importWorkspaceIcon(from url: URL) -> String? {
        guard let img = NSImage(contentsOf: url), img.isValid, let png = img.pngData(maxSide: 128) else { return nil }
        let name = "ws-\(UUID().uuidString).png"
        do { try png.write(to: Storage.iconsDir.appendingPathComponent(name), options: .atomic) } catch { return nil }
        return name
    }

    func removeWorkspaceIcon(_ file: String) {
        workspaceImages[file] = nil
        try? FileManager.default.removeItem(at: Storage.iconsDir.appendingPathComponent(file))
    }
}

/// 不依赖第三方图标服务：只向网站本身请求
enum IconFetcher {
    static func fetch(candidates initial: [URL], page: URL?) async -> NSImage? {
        var candidates = initial
        if let page {
            if let (data, response) = try? await URLSession.shared.data(for: request(page)) {
                let base = response.url ?? page
                let html = String(decoding: data.prefix(500_000), as: UTF8.self)
                candidates += parseIconLinks(html, base: base)
                candidates += rootIcons(base)
            }
            candidates += rootIcons(page)
        }
        var seen = Set<URL>()
        for url in candidates where seen.insert(url).inserted {
            guard let (data, response) = try? await URLSession.shared.data(for: request(url)),
                  (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty,
                  let image = NSImage(data: data), image.isValid, image.size.width > 0 else { continue }
            return image
        }
        return nil
    }

    private static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 10)
        r.setValue(SafariUA.value, forHTTPHeaderField: "User-Agent")
        return r
    }

    private static func rootIcons(_ url: URL) -> [URL] {
        guard let scheme = url.scheme, let host = url.host,
              let origin = URL(string: "\(scheme)://\(host)") else { return [] }
        return [origin.appendingPathComponent("apple-touch-icon.png"), origin.appendingPathComponent("favicon.ico")]
    }

    /// 从 HTML 里找 <link rel="...icon..." href="...">：apple-touch-icon 优先，其余按尺寸从大到小
    static func parseIconLinks(_ html: String, base: URL) -> [URL] {
        guard let tagRegex = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: .caseInsensitive) else { return [] }
        var touch: [URL] = []
        var others: [(URL, Int)] = []
        for m in tagRegex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(m.range, in: html) else { continue }
            let tag = String(html[r])
            guard let rel = attribute("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  !rel.contains("mask-icon"), let href = attribute("href", in: tag),
                  let url = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL
            else { continue }
            if rel.contains("apple-touch-icon") {
                touch.append(url)
            } else {
                let size = attribute("sizes", in: tag)
                    .flatMap { Int($0.lowercased().split(separator: "x").first ?? "") } ?? 0
                others.append((url, size))
            }
        }
        return touch + others.sorted { $0.1 > $1.1 }.map(\.0)
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for i in 1...3 {
            if let r = Range(m.range(at: i), in: tag) { return String(tag[r]) }
        }
        return nil
    }
}

extension NSImage {
    /// 等比缩放到最长边不超过 maxSide，输出 PNG
    func pngData(maxSide: CGFloat) -> Data? {
        let s = size
        guard s.width > 0, s.height > 0 else { return nil }
        let scale = min(1, maxSide / max(s.width, s.height))
        let w = max(1, Int((s.width * scale).rounded())), h = max(1, Int((s.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - 视图

/// 网站图标；还没抓到时显示地球图标，并顺手触发抓取
struct SiteIcon: View {
    let url: URL
    var size: CGFloat = 16
    @EnvironmentObject var icons: IconStore

    var body: some View {
        Group {
            if let img = icons.icon(for: url) {
                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "globe").resizable().aspectRatio(contentMode: .fit)
                    .foregroundStyle(.secondary).padding(size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .onAppear { icons.ensure(url) }
    }
}

/// 工作区图标：本地上传的图片优先，否则用系统图标
struct WorkspaceIconView: View {
    let workspace: Workspace
    var size: CGFloat = 16
    @EnvironmentObject var icons: IconStore

    var body: some View {
        if let file = workspace.iconFile, let img = icons.workspaceImage(file) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
        } else {
            Image(systemName: workspace.symbol)
                .frame(width: size, height: size)
        }
    }
}
