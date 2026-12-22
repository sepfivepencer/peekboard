import AppKit
import WebKit

/// 用 WebKit 的扩展接口运行插件。每个账号一个独立的控制器：
/// 插件只能看到这个账号的网页和 Cookie，在不同账号里各存各的数据。
@available(macOS 15.4, *)
@MainActor
final class ExtensionEngine: NSObject {
    private unowned let store: ExtensionStore
    private weak var model: AppModel?

    private var files: [UUID: WKWebExtension] = [:]
    private var controllers: [UUID: WKWebExtensionController] = [:]
    /// 账号 → 插件 → 运行中的实例
    private var contexts: [UUID: [UUID: WKWebExtensionContext]] = [:]
    private var windows: [UUID: ExtensionWindow] = [:]
    /// 卡片 → 插件看到的标签页
    private var tabs: [UUID: ExtensionTab] = [:]
    /// 插件自己打开的页面（设置页、欢迎页），每个是一个独立小窗口
    private var pages: [ExtensionPage] = []
    /// 同一个插件在好几个账号里启动时，欢迎页只开一次
    private var recentPages: [String: Date] = [:]
    /// 工具栏按钮的位置，插件弹窗从这里弹出
    private var anchors: [UUID: WeakView] = [:]

    private struct WeakView { weak var view: NSView? }

    init(store: ExtensionStore, model: AppModel) {
        self.store = store
        self.model = model
        super.init()
        guard Debug.enabled else { return }
        NotificationCenter.default.addObserver(forName: WKWebExtensionContext.errorsDidUpdateNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let context = note.object as? WKWebExtensionContext else { return }
                Debug.log("extension \(context.webExtension.displayName ?? "?") errors: \(context.errors.map(\.localizedDescription))")
            }
        }
    }

    // MARK: 检查和加载

    /// 导入时读出名称、图标、权限，交给用户确认
    func inspect(_ folder: URL, installed: [InstalledExtension]) async throws -> PendingExtension {
        let ext: WKWebExtension
        do { ext = try await WKWebExtension(resourceBaseURL: folder) }
        catch { throw ExtensionImportError("WebKit 读不了这个插件：\(error.localizedDescription)") }
        let name = ext.displayName ?? folder.lastPathComponent
        let raw = (ext.manifest["permissions"] as? [Any] ?? []).compactMap { $0 as? String }
        let unsupported = raw.filter { !ExtensionPermissionText.isKnown($0) && !$0.contains("://") && $0 != "<all_urls>" }
        let patterns = ext.allRequestedMatchPatterns
        return PendingExtension(
            folder: folder, name: name, version: ext.displayVersion ?? ext.version ?? "",
            summary: ext.displayDescription ?? "", icon: ext.icon(for: CGSize(width: 64, height: 64)),
            permissions: ext.requestedPermissions.map(\.rawValue).sorted(),
            patterns: patterns.map(\.string).sorted(),
            allSites: patterns.contains { $0.matchesAllHosts },
            unsupported: unsupported.sorted(),
            warnings: ext.errors.map(\.localizedDescription),
            replacing: installed.first { $0.name == name })
    }

    func loadFiles(_ ext: InstalledExtension) async {
        guard files[ext.id] == nil else { return }
        do { files[ext.id] = try await WKWebExtension(resourceBaseURL: ext.folder) }
        catch { store.errors[ext.id] = ["加载失败：\(error.localizedDescription)"] }
    }

    /// 账号的扩展控制器；第一次用到时创建，并装上在这个账号启用的插件
    func controller(for accountID: UUID) -> WKWebExtensionController? {
        if let c = controllers[accountID] { return c }
        guard let model, model.account(accountID) != nil else { return nil }
        let config = WKWebExtensionController.Configuration(identifier: accountID)
        config.defaultWebsiteDataStore = model.pool.store(for: accountID)
        let c = WKWebExtensionController(configuration: config)
        c.delegate = self
        controllers[accountID] = c
        windows[accountID] = ExtensionWindow(accountID: accountID, engine: self)
        sync(accountID)
        return c
    }

    func syncAll() { controllers.keys.forEach(sync) }

    /// 让一个账号里运行的插件和用户的设置一致
    private func sync(_ accountID: UUID) {
        guard let controller = controllers[accountID] else { return }
        let wanted = store.list.filter { $0.applies(to: accountID) && files[$0.id] != nil }
        for id in Array((contexts[accountID] ?? [:]).keys) where !wanted.contains(where: { $0.id == id }) {
            unload(id, from: accountID)
        }
        for ext in wanted where contexts[accountID]?[ext.id] == nil {
            guard let file = files[ext.id] else { continue }
            let context = WKWebExtensionContext(for: file)
            // 固定的标识，插件保存的数据下次启动还在
            context.uniqueIdentifier = ext.id.uuidString
            if let base = URL(string: "webkit-extension://\(ext.id.uuidString.lowercased())/") { context.baseURL = base }
            context.isInspectable = true
            context.inspectionName = "\(ext.name)（\(model?.account(accountID)?.name ?? "")）"
            applyGrants(ext, to: context)
            do {
                try controller.load(context)
                contexts[accountID, default: [:]][ext.id] = context
                context.didFocusWindow(windows[accountID])
            } catch {
                store.errors[ext.id] = ["在账号“\(model?.account(accountID)?.name ?? "")”里启动失败：\(error.localizedDescription)"]
            }
        }
        store.revision += 1
    }

    private func applyGrants(_ ext: InstalledExtension, to context: WKWebExtensionContext) {
        for p in ext.grantedPermissions {
            context.setPermissionStatus(.grantedExplicitly, for: WKWebExtension.Permission(rawValue: p))
        }
        for s in ext.grantedPatterns {
            if let pattern = try? WKWebExtension.MatchPattern(string: s) {
                context.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
        }
    }

    private func unload(_ id: UUID, from accountID: UUID) {
        guard let context = contexts[accountID]?.removeValue(forKey: id) else { return }
        for page in pages where page.accountID == accountID && page.extensionID == id { page.window.close() }
        try? controllers[accountID]?.unload(context)
    }

    /// 更新或删除插件前：从所有账号卸下，并忘掉已读入的文件
    func unloadEverywhere(_ id: UUID) {
        for accountID in Array(contexts.keys) { unload(id, from: accountID) }
        files[id] = nil
        store.revision += 1
    }

    /// 放开一个账号的登录存储（退出登录、删除账号前）
    func release(account accountID: UUID) {
        for page in pages where page.accountID == accountID { page.window.close() }
        for id in Array((contexts[accountID] ?? [:]).keys) { unload(id, from: accountID) }
        contexts[accountID] = nil
        controllers[accountID] = nil
        windows[accountID] = nil
        store.revision += 1
    }

    /// 删除插件保存的数据；extensionID 为 nil 时删这个账号里所有插件的
    func purgeData(account accountID: UUID, extensionID: UUID?) async {
        let controller = controllers[accountID]
            ?? WKWebExtensionController(configuration: .init(identifier: accountID))
        let types = WKWebExtensionController.allExtensionDataTypes
        let records = await controller.dataRecords(ofTypes: types)
            .filter { extensionID == nil || $0.uniqueIdentifier == extensionID?.uuidString }
        if !records.isEmpty { await controller.removeData(ofTypes: types, from: records) }
        // WebKit 只删插件存的数据，会留下状态和规则文件，这里一起清掉
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        var leftover = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WebKit/\(bundleID)/WebExtensions/\(accountID.uuidString)", isDirectory: true)
        if let extensionID { leftover.appendPathComponent(extensionID.uuidString, isDirectory: true) }
        try? FileManager.default.removeItem(at: leftover)
    }

    // MARK: 卡片 ↔ 标签页

    func tabOpened(_ card: Card) {
        let cardID = card.id
        let tab = ExtensionTab(accountID: card.accountID, cardID: cardID, engine: self) { [weak model] in model?.pool.liveView(cardID) }
        tabs[cardID] = tab
        controllers[card.accountID]?.didOpenTab(tab)
    }

    func tabClosed(_ cardID: UUID) {
        guard let tab = tabs.removeValue(forKey: cardID) else { return }
        controllers[tab.accountID]?.didCloseTab(tab)
    }

    func tabChanged(_ cardID: UUID, _ properties: WKWebExtension.TabChangedProperties) {
        guard let tab = tabs[cardID] else { return }
        controllers[tab.accountID]?.didChangeTabProperties(properties, for: tab)
    }

    /// 放大了某张卡片：它就是这个账号的"当前标签页"
    func activeCardChanged(from old: UUID?, to new: UUID?) {
        guard let new, let tab = tabs[new] else { return }
        let previous = old.flatMap { tabs[$0] }.flatMap { $0.accountID == tab.accountID ? $0 : nil }
        controllers[tab.accountID]?.didActivateTab(tab, previousActiveTab: previous)
        store.revision += 1
    }

    /// 按卡片墙的顺序，只含这个账号正在运行的网页
    fileprivate func openTabs(in accountID: UUID) -> [ExtensionTab] {
        let cards = model?.workspaces.flatMap(\.cards) ?? []
        return cards.compactMap { tabs[$0.id] }.filter { $0.accountID == accountID }
            + pages.filter { $0.accountID == accountID }.map(\.tab)
    }

    fileprivate func activeTab(in accountID: UUID) -> ExtensionTab? {
        if let page = pages.first(where: { $0.accountID == accountID && $0.window.isKeyWindow }) { return page.tab }
        guard let id = model?.openCardID, let tab = tabs[id], tab.accountID == accountID else { return nil }
        return tab
    }

    fileprivate func window(for accountID: UUID) -> ExtensionWindow? { windows[accountID] }

    fileprivate func activate(_ tab: ExtensionTab) {
        if let cardID = tab.cardID { model?.jump(to: cardID) }
        else { pages.first { $0.tab === tab }?.window.makeKeyAndOrderFront(nil) }
    }

    /// 插件要求关闭标签页：卡片只休眠，不删除
    fileprivate func close(_ tab: ExtensionTab) {
        if let cardID = tab.cardID { model?.sleepCards([cardID]) }
        else { pages.first { $0.tab === tab }?.window.close() }
    }

    // MARK: 工具栏按钮和弹窗

    func icon(_ id: UUID) -> NSImage? { files[id]?.icon(for: CGSize(width: 32, height: 32)) }

    func buttons(for card: Card) -> [ExtensionButton] {
        let running = contexts[card.accountID] ?? [:]
        return store.list.compactMap { ext in
            guard let context = running[ext.id], let action = context.action(for: tabs[card.id]) else { return nil }
            let size = CGSize(width: 18, height: 18)
            return ExtensionButton(id: ext.id, label: action.label.isEmpty ? ext.name : action.label,
                                   icon: action.icon(for: size) ?? context.webExtension.icon(for: size),
                                   badge: action.badgeText, enabled: action.isEnabled)
        }
    }

    func setAnchor(_ view: NSView, for id: UUID) { anchors[id] = WeakView(view: view) }

    func press(_ id: UUID, card: Card) {
        guard let context = contexts[card.accountID]?[id], let tab = tabs[card.id] else { return }
        context.performAction(for: tab) // 有弹窗的插件会回调 presentActionPopup
    }

    // MARK: 插件自己的页面

    func hasOptions(_ id: UUID) -> Bool { files[id]?.hasOptionsPage ?? false }

    /// 设置按账号分开保存；优先打开当前放大的卡片所在账号的设置
    func openOptions(_ id: UUID) {
        guard let model, let ext = store.list.first(where: { $0.id == id }) else { return }
        let current = model.openCardID.flatMap { model.card($0)?.accountID }
        let candidates = [current].compactMap { $0 } + model.accounts.map(\.id)
        guard let accountID = candidates.first(where: { ext.applies(to: $0) }), controller(for: accountID) != nil,
              let context = contexts[accountID]?[id], let url = context.optionsPageURL else { return }
        _ = openPage(url, context: context, accountID: accountID)
    }

    private func location(of context: WKWebExtensionContext) -> (account: UUID, ext: UUID)? {
        for (accountID, running) in contexts {
            if let id = running.first(where: { $0.value === context })?.key { return (accountID, id) }
        }
        return nil
    }

    fileprivate func canLoad(_ url: URL, context: WKWebExtensionContext) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "https" || scheme == "http" || scheme == context.baseURL.scheme?.lowercased()
    }

    private func openPage(_ url: URL, context: WKWebExtensionContext, accountID: UUID) -> ExtensionTab? {
        guard let model, let id = location(of: context)?.ext, canLoad(url, context: context) else { return nil }
        let config: WKWebViewConfiguration
        if url.scheme == context.baseURL.scheme {
            guard let own = context.webViewConfiguration else { return nil }
            config = own
        } else {
            config = WKWebViewConfiguration()
            config.websiteDataStore = model.pool.store(for: accountID)
            config.webExtensionController = controllers[accountID]
        }
        let page = ExtensionPage(accountID: accountID, extensionID: id, configuration: config,
                                 title: "\(context.webExtension.displayName ?? "插件") · \(model.account(accountID)?.name ?? "")",
                                 engine: self) { [weak self] page in
            guard let self else { return }
            self.pages.removeAll { $0 === page }
            self.controllers[accountID]?.didCloseTab(page.tab)
        }
        pages.append(page)
        controllers[accountID]?.didOpenTab(page.tab)
        page.webView.load(URLRequest(url: url))
        page.window.center()
        page.window.makeKeyAndOrderFront(nil)
        return page.tab
    }

    // MARK: 询问权限

    private func ask(_ context: WKWebExtensionContext, wants items: [String], answer: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "“\(context.webExtension.displayName ?? "插件")”想要更多权限"
        alert.informativeText = items.prefix(8).map { "• \($0)" }.joined(separator: "\n")
            + (items.count > 8 ? "\n……共 \(items.count) 项" : "")
        alert.icon = context.webExtension.icon(for: CGSize(width: 64, height: 64))
        // 默认按钮是"不允许"，误按回车不会放行
        alert.addButton(withTitle: "不允许")
        alert.addButton(withTitle: "允许")
        if let window = NSApp.mainWindow ?? NSApp.windows.first(where: \.isVisible) {
            alert.beginSheetModal(for: window) { answer($0 == .alertSecondButtonReturn) }
        } else {
            answer(alert.runModal() == .alertSecondButtonReturn)
        }
    }

    /// 用户同意的权限记下来，并给到这个插件在所有账号里的实例
    private func remember(_ context: WKWebExtensionContext, permissions: [String] = [], patterns: [String] = []) {
        guard let id = location(of: context)?.ext else { return }
        store.addGrants(id, permissions: permissions, patterns: patterns)
        guard let ext = store.list.first(where: { $0.id == id }) else { return }
        for running in contexts.values { if let c = running[id] { applyGrants(ext, to: c) } }
    }
}

// MARK: - WebKit 回调

@available(macOS 15.4, *)
extension ExtensionEngine: WKWebExtensionControllerDelegate {
    private func accountID(of controller: WKWebExtensionController) -> UUID? {
        controllers.first { $0.value === controller }?.key
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        accountID(of: controller).flatMap { windows[$0] }.map { [$0] } ?? []
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        accountID(of: controller).flatMap { windows[$0] }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        guard let url = configuration.url, let accountID = accountID(of: controller),
              let id = location(of: extensionContext)?.ext else {
            return completionHandler(nil, ExtensionImportError("不能打开空白标签页"))
        }
        // 插件刚装好时会在每个账号里各打开一次欢迎页，只留第一个
        let key = "\(id) \(url.path) \(url.host ?? "")"
        if let last = recentPages[key], Date().timeIntervalSince(last) < 10 {
            return completionHandler(nil, ExtensionImportError("这个页面刚刚已经打开过"))
        }
        recentPages[key] = Date()
        if let tab = openPage(url, context: extensionContext, accountID: accountID) { completionHandler(tab, nil) }
        else { completionHandler(nil, ExtensionImportError("不允许打开这个网址")) }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        guard let accountID = accountID(of: controller), let url = extensionContext.optionsPageURL,
              openPage(url, context: extensionContext, accountID: accountID) != nil else {
            return completionHandler(ExtensionImportError("这个插件没有设置页"))
        }
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        ask(extensionContext, wants: permissions.map { ExtensionPermissionText.label($0.rawValue) }.sorted()) { ok in
            if ok { self.remember(extensionContext, permissions: permissions.map(\.rawValue)) }
            completionHandler(ok ? permissions : [], nil)
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        let hosts = Set(urls.compactMap(\.host)).sorted()
        ask(extensionContext, wants: hosts.map { "读取和修改 \($0) 上的网页" }) { ok in
            completionHandler(ok ? urls : [], nil)
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController,
                                promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        let items = matchPatterns.map { $0.matchesAllHosts ? "读取和修改所有网站上的网页" : "读取和修改 \($0.string)" }
        ask(extensionContext, wants: Set(items).sorted()) { ok in
            if ok { self.remember(extensionContext, patterns: matchPatterns.map(\.string)) }
            completionHandler(ok ? matchPatterns : [], nil)
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action,
                                forExtensionContext context: WKWebExtensionContext) {
        store.revision += 1
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let popover = action.popupPopover else { return completionHandler(ExtensionImportError("弹窗没有内容")) }
        let anchor = location(of: context).flatMap { anchors[$0.ext]?.view }
        if let anchor, anchor.window != nil {
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        } else if let view = NSApp.mainWindow?.contentView {
            popover.show(relativeTo: NSRect(x: view.bounds.maxX - 40, y: view.bounds.maxY - 1, width: 1, height: 1),
                         of: view, preferredEdge: .minY)
        } else {
            return completionHandler(ExtensionImportError("没有可以显示弹窗的窗口"))
        }
        completionHandler(nil)
    }
}

// MARK: - 插件看到的窗口和标签页

@available(macOS 15.4, *)
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    let accountID: UUID
    private weak var engine: ExtensionEngine?

    init(accountID: UUID, engine: ExtensionEngine) {
        self.accountID = accountID
        self.engine = engine
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { engine?.openTabs(in: accountID) ?? [] }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { engine?.activeTab(in: accountID) }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { NSApp.mainWindow?.frame ?? .null }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { (NSApp.mainWindow?.screen ?? NSScreen.main)?.frame ?? .null }
}

@available(macOS 15.4, *)
@MainActor
final class ExtensionTab: NSObject, WKWebExtensionTab {
    let accountID: UUID
    /// nil = 插件自己打开的页面
    let cardID: UUID?
    private weak var engine: ExtensionEngine?
    private let resolve: () -> WKWebView?

    init(accountID: UUID, cardID: UUID?, engine: ExtensionEngine, webView: @escaping () -> WKWebView?) {
        self.accountID = accountID
        self.cardID = cardID
        self.engine = engine
        self.resolve = webView
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { engine?.window(for: accountID) }
    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        engine?.openTabs(in: accountID).firstIndex { $0 === self } ?? NSNotFound
    }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { resolve() }
    func title(for context: WKWebExtensionContext) -> String? { resolve()?.title }
    func url(for context: WKWebExtensionContext) -> URL? { resolve()?.url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !(resolve()?.isLoading ?? false) }
    func size(for context: WKWebExtensionContext) -> CGSize { resolve()?.frame.size ?? .zero }
    func isSelected(for context: WKWebExtensionContext) -> Bool { engine?.activeTab(in: accountID) === self }

    func zoomFactor(for context: WKWebExtensionContext) -> Double { Double(resolve()?.pageZoom ?? 1) }
    func setZoomFactor(_ zoomFactor: Double, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        resolve()?.pageZoom = CGFloat(zoomFactor)
        completionHandler(nil)
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        guard let engine, engine.canLoad(url, context: context) else {
            return completionHandler(ExtensionImportError("不允许打开这个网址"))
        }
        resolve()?.load(URLRequest(url: url))
        completionHandler(nil)
    }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if fromOrigin { resolve()?.reloadFromOrigin() } else { resolve()?.reload() }
        completionHandler(nil)
    }
    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        resolve()?.goBack()
        completionHandler(nil)
    }
    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        resolve()?.goForward()
        completionHandler(nil)
    }
    func activate(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        engine?.activate(self)
        completionHandler(nil)
    }
    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        engine?.close(self)
        completionHandler(nil)
    }
}

/// 插件打开的设置页 / 欢迎页窗口
@available(macOS 15.4, *)
@MainActor
final class ExtensionPage: NSObject, NSWindowDelegate {
    let accountID: UUID
    let extensionID: UUID
    let webView: WKWebView
    let window: NSWindow
    let tab: ExtensionTab
    private let onClose: (ExtensionPage) -> Void

    init(accountID: UUID, extensionID: UUID, configuration: WKWebViewConfiguration, title: String,
         engine: ExtensionEngine, onClose: @escaping (ExtensionPage) -> Void) {
        self.accountID = accountID
        self.extensionID = extensionID
        self.onClose = onClose
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 680), configuration: configuration)
        view.customUserAgent = SafariUA.value
        view.isInspectable = true
        webView = view
        tab = ExtensionTab(accountID: accountID, cardID: nil, engine: engine) { [weak view] in view }
        window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        window.delegate = nil
        webView.stopLoading()
        window.contentView = nil
        onClose(self)
    }
}
