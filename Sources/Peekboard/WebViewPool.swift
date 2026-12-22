import AppKit
import WebKit

/// 管理所有 WKWebView：按账号分配独立的登录存储、LRU 保活、截图。
@MainActor
final class WebViewPool: NSObject, ObservableObject {
    @Published private(set) var snapshots: [UUID: NSImage] = [:]
    @Published private(set) var status: [UUID: CardStatus] = [:]
    @Published private(set) var titles: [UUID: String] = [:]
    /// 正在播放、而且截图是黑屏的卡片（大概率是 DRM 保护的视频）
    @Published private(set) var drmBlank: Set<UUID> = []
    @Published private(set) var liveCount = 0
    /// 进入一个工作区时自动加载的网页数（其余的点开才加载）。
    /// 不再有全局上限：离开的工作区按它的保活时间到点休眠（见 AppModel.checkKeepAlive）。
    @Published var maxLive = 6 {
        didSet { if maxLive > oldValue { model?.wakeCurrentWorkspace() } }
    }

    weak var model: AppModel?
    private var views: [UUID: WKWebView] = [:]
    private var stores: [UUID: WKWebsiteDataStore] = [:]
    private var observations: [UUID: NSKeyValueObservation] = [:]
    /// WKWebView → 卡片 ID（导航回调里用来找到是哪张卡片）
    private var cardIDs: [ObjectIdentifier: UUID] = [:]
    private var popups: [ObjectIdentifier: NSWindow] = [:]
    private var timer: Timer?

    // MARK: 登录存储

    /// 同一个账号的所有卡片共用一份存储；不同账号完全隔离。
    func store(for accountID: UUID) -> WKWebsiteDataStore {
        if let s = stores[accountID] { return s }
        let s = WKWebsiteDataStore(forIdentifier: accountID)
        stores[accountID] = s
        return s
    }

    func forgetStore(_ accountID: UUID) { stores[accountID] = nil }

    // MARK: 网页

    func isLive(_ id: UUID) -> Bool { views[id] != nil }
    /// 所有运行中的网页（资源监控用）
    var allViews: [UUID: WKWebView] { views }
    func liveView(_ id: UUID) -> WKWebView? { views[id] }

    @discardableResult
    func wake(_ card: Card) -> WKWebView {
        if let wv = views[card.id] { return wv }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = store(for: card.accountID)
        config.preferences.isElementFullscreenEnabled = true
        config.mediaTypesRequiringUserActionForPlayback = []
        if #available(macOS 15.4, *) {
            config.webExtensionController = model?.extensions.engine?.controller(for: card.accountID)
        }

        let wv = WKWebView(frame: NSRect(origin: .zero, size: model?.pageSize ?? CGSize(width: 1040, height: 768)),
                           configuration: config)
        wv.customUserAgent = SafariUA.value
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsMagnification = false // 捏合手势留给"回到墙面"
        wv.isInspectable = true
        wv.uiDelegate = self
        wv.navigationDelegate = self
        cardIDs[ObjectIdentifier(wv)] = card.id

        let id = card.id
        observations[id] = wv.observe(\.title, options: [.new]) { [weak self] wv, _ in
            MainActor.assumeIsolated {
                self?.titles[id] = wv.title
                if #available(macOS 15.4, *) { self?.model?.extensions.engine?.tabChanged(id, .title) }
            }
        }
        views[id] = wv
        status[id] = .live
        liveCount = views.count
        // 先告诉插件有新标签页，再加载网页
        if #available(macOS 15.4, *) { model?.extensions.engine?.tabOpened(card) }
        wv.load(URLRequest(url: card.url))
        return wv
    }

    func discard(_ id: UUID, deleteSnapshot: Bool = false) {
        if let wv = views.removeValue(forKey: id) {
            if #available(macOS 15.4, *) { model?.extensions.engine?.tabClosed(id) }
            cardIDs[ObjectIdentifier(wv)] = nil
            wv.stopLoading()
            wv.removeFromSuperview()
        }
        observations[id]?.invalidate()
        observations[id] = nil
        status[id] = .sleeping
        drmBlank.remove(id)
        if deleteSnapshot {
            snapshots[id] = nil
            try? FileManager.default.removeItem(at: Storage.snapshotURL(id))
        }
        liveCount = views.count
    }

    /// 后台网页是否正在播放音视频（不在窗口里也能问）
    func isPlaying(_ id: UUID) async -> Bool {
        guard let wv = views[id] else { return false }
        return await wv.requestMediaPlaybackState() == .playing
    }

    func reload(_ id: UUID) { views[id]?.reload() }
    func goBack(_ id: UUID) { views[id]?.goBack() }
    func goForward(_ id: UUID) { views[id]?.goForward() }

    /// 网页标题里的未读数，例如 Gmail 的 "Inbox (3)"
    func unreadCount(_ id: UUID) -> Int? {
        guard let t = titles[id], let r = t.range(of: #"\((\d+)\)"#, options: .regularExpression) else { return nil }
        return Int(t[r].dropFirst().dropLast())
    }

    // MARK: 截图

    @discardableResult
    func snapshot(_ id: UUID) async -> NSImage? {
        guard let wv = views[id], wv.window != nil else { return nil }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = 800
        guard let image = try? await wv.takeSnapshot(configuration: config) else { return nil }
        let media = await wv.requestMediaPlaybackState()
        let playing = media == .playing
        if views[id] != nil { status[id] = playing ? .playing : .live }

        if playing && Self.darkRatio(image) > 0.9 {
            drmBlank.insert(id) // 黑屏：保留播放前的那张截图
            return image
        }
        drmBlank.remove(id)
        snapshots[id] = image
        Self.writeJPEG(image, to: Storage.snapshotURL(id))
        return image
    }

    /// 供"截图测试"按钮使用：不更新缓存，只返回结果
    func snapshotTest(_ id: UUID) async -> SnapshotTestResult {
        guard let wv = views[id] else { return SnapshotTestResult(image: nil, darkRatio: 0, media: "—", error: "网页没有加载") }
        do {
            let config = WKSnapshotConfiguration()
            config.snapshotWidth = 800
            let image = try await wv.takeSnapshot(configuration: config)
            let media = await wv.requestMediaPlaybackState()
            return SnapshotTestResult(image: image, darkRatio: Self.darkRatio(image), media: media.label, error: nil)
        } catch {
            return SnapshotTestResult(image: nil, darkRatio: 0, media: "—", error: error.localizedDescription)
        }
    }

    func startRefreshTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refreshVisibleSnapshots() }
        }
    }

    private func refreshVisibleSnapshots() async {
        for id in Array(views.keys) where id != model?.openCardID {
            await snapshot(id)
        }
    }

    func loadSnapshotsFromDisk(ids: [UUID]) {
        for id in ids {
            if let img = NSImage(contentsOf: Storage.snapshotURL(id)) { snapshots[id] = img }
            status[id] = .sleeping
        }
    }

    /// 图片里接近纯黑的像素比例（0–1）
    static func darkRatio(_ image: NSImage) -> Double {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        let w = 32, h = 20
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return 0 }
        var dark = 0
        for i in 0..<(w * h) where Int(px[i * 4]) + Int(px[i * 4 + 1]) + Int(px[i * 4 + 2]) < 36 { dark += 1 }
        return Double(dark) / Double(w * h)
    }

    private static func writeJPEG(_ image: NSImage, to url: URL) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - 页面加载完：读出页面声明的网站图标

extension WebViewPool: WKNavigationDelegate {
    private static let iconScript = """
    Array.from(document.querySelectorAll('link[rel~="icon"], link[rel="shortcut icon"], link[rel^="apple-touch-icon"]'))
      .map(l => [l.rel || '', (l.sizes && l.sizes.value) || '', l.href])
    """

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard #available(macOS 15.4, *), let id = cardIDs[ObjectIdentifier(webView)] else { return }
        model?.extensions.engine?.tabChanged(id, [.URL, .loading])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if #available(macOS 15.4, *), let id = cardIDs[ObjectIdentifier(webView)] {
            model?.extensions.engine?.tabChanged(id, .loading)
        }
        guard let id = cardIDs[ObjectIdentifier(webView)], let cardURL = model?.card(id)?.url,
              model?.icons.icon(for: cardURL) == nil else { return }
        webView.evaluateJavaScript(Self.iconScript) { [weak self] result, _ in
            let rows = (result as? [[String]]) ?? []
            let touch = rows.filter { $0[0].lowercased().contains("apple-touch") }.compactMap { URL(string: $0[2]) }
            let others = rows.filter { !$0[0].lowercased().contains("apple-touch") }
                .sorted { (Int($0[1].split(separator: "x").first ?? "") ?? 0) > (Int($1[1].split(separator: "x").first ?? "") ?? 0) }
                .compactMap { URL(string: $0[2]) }
            MainActor.assumeIsolated { self?.model?.icons.offer(touch + others, for: cardURL) }
        }
    }
}

// MARK: - 弹窗（OAuth 登录弹窗需要保留 window.opener）

extension WebViewPool: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // 普通的 target=_blank 链接：在当前卡片里打开
        guard windowFeatures.width != nil || windowFeatures.height != nil else {
            webView.load(navigationAction.request)
            return nil
        }
        let size = NSSize(width: windowFeatures.width?.doubleValue ?? 520,
                          height: windowFeatures.height?.doubleValue ?? 680)
        let popup = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        popup.customUserAgent = SafariUA.value
        popup.uiDelegate = self
        let window = NSWindow(contentRect: popup.frame, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.contentView = popup
        window.title = "登录"
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        popups[ObjectIdentifier(popup)] = window
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) {
        popups.removeValue(forKey: ObjectIdentifier(webView))?.close()
    }
}

struct SnapshotTestResult: Identifiable {
    let id = UUID()
    let image: NSImage?
    let darkRatio: Double
    let media: String
    let error: String?
}

extension WKMediaPlaybackState {
    var label: String {
        switch self {
        case .none: return "没有媒体"
        case .playing: return "正在播放"
        case .paused: return "已暂停"
        case .suspended: return "已挂起"
        @unknown default: return "未知"
        }
    }
}
