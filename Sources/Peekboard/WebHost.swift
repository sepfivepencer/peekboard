import SwiftUI
import WebKit

/// 把同一个 WKWebView 放进卡片（缩略图）或全屏（可交互）。
/// 缩略图模式：网页仍按 1280×800 排版，再整体缩小显示，所以墙上的卡片是"活的"。
struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    let thumbnail: Bool
    /// 缩略图模式下网页的排版尺寸（= 放大后的尺寸）
    var pageSize: CGSize = CGSize(width: 1040, height: 768)

    func makeNSView(context: Context) -> WebHostView { WebHostView() }

    func updateNSView(_ view: WebHostView, context: Context) {
        view.thumbnail = thumbnail
        view.pageSize = pageSize
        view.attach(webView)
    }

    static func dismantleNSView(_ view: WebHostView, coordinator: ()) {
        view.detach()
    }
}

final class WebHostView: NSView {
    var thumbnail = false {
        didSet { if oldValue != thumbnail { needsLayout = true } }
    }
    var pageSize = CGSize(width: 1040, height: 768) {
        didSet { if oldValue != pageSize { needsLayout = true } }
    }
    private weak var webView: WKWebView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func attach(_ wv: WKWebView) {
        if wv.superview !== self {
            wv.removeFromSuperview()
            addSubview(wv)
        }
        webView = wv
        needsLayout = true
    }

    func detach() {
        if let wv = webView, wv.superview === self { wv.removeFromSuperview() }
        webView = nil
    }

    override func layout() {
        super.layout()
        guard let wv = webView else { return }
        if !thumbnail { Debug.log("host full bounds=\(bounds) inWindow=\(convert(bounds, to: nil)) win=\(window?.contentView?.bounds ?? .zero)") }
        if thumbnail {
            // 网页按放大后的尺寸排版，放在左上角原点，再整体缩小到卡片大小
            // （AppKit 托管图层的 sublayerTransform 以左上角为原点生效）
            let v = pageSize
            let s = min(bounds.width / v.width, bounds.height / v.height)
            wv.frame = NSRect(origin: .zero, size: v)
            layer?.sublayerTransform = CATransform3DMakeScale(s, s, 1)
            layer?.cornerRadius = 10
        } else {
            layer?.sublayerTransform = CATransform3DIdentity
            layer?.cornerRadius = 0
            wv.frame = bounds
        }
    }

    /// 缩略图不接收鼠标，点击交给 SwiftUI（点击即放大）
    override func hitTest(_ point: NSPoint) -> NSView? {
        thumbnail ? nil : super.hitTest(point)
    }
}
