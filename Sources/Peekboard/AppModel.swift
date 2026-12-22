import SwiftUI
import WebKit

@MainActor
final class AppModel: ObservableObject {
    @Published var accounts: [Account] = [] { didSet { save() } }
    @Published var workspaces: [Workspace] = [] { didSet { save() } }
    @Published var selectedWorkspaceID: UUID? {
        didSet { if oldValue != selectedWorkspaceID { workspaceDidChange(from: oldValue) } }
    }
    /// 已经离开、但网页还在保活的工作区 → 离开的时间
    @Published private(set) var backgroundSince: [UUID: Date] = [:]
    private var keepAliveTimer: Timer?
    /// 当前放大打开的卡片
    @Published private(set) var openCardID: UUID? {
        didSet {
            guard oldValue != openCardID else { return }
            if #available(macOS 15.4, *) { extensions.engine?.activeCardChanged(from: oldValue, to: openCardID) }
        }
    }
    /// 放大动画结束后才显示实时网页；动画过程中显示截图，保证丝滑
    @Published private(set) var showLive = false
    /// 刚缩回墙面的卡片，动画期间先显示截图
    @Published private(set) var settlingCardID: UUID?
    /// 放大后网页区域的尺寸。卡片里的网页也按这个尺寸排版再缩小，
    /// 这样放大/缩回只是纯缩放，不会重新排版（不跳、不裁切）。
    @Published private(set) var pageSize = CGSize(width: 1040, height: 768)

    func updatePageSize(_ size: CGSize) {
        let rounded = CGSize(width: size.width.rounded(), height: size.height.rounded())
        guard rounded.width > 200, rounded.height > 200,
              abs(rounded.width - pageSize.width) >= 1 || abs(rounded.height - pageSize.height) >= 1 else { return }
        pageSize = rounded
    }

    let pool = WebViewPool()
    let icons = IconStore()
    let monitor = ResourceMonitor()
    let extensions = ExtensionStore()
    /// 插件加载好之前不打开网页，这样插件从第一次加载起就生效
    private var extensionsReady = false
    /// 不回弹的弹簧：没有过冲，就不会在动画尾声反复改变网页尺寸
    static let zoom = Animation.spring(response: 0.38, dampingFraction: 1.0)
    private var isLoading = true
    private var pinchTotal: CGFloat = 0
    private var monitors: [Any] = []

    init() {
        Migration.run() // 先迁移旧名字下的登录数据，再创建任何网页
        load()
        isLoading = false
        save() // 第一次启动时把默认数据（含账号 ID）写盘，否则下次启动登录会丢
        selectedWorkspaceID = workspaces.first?.id
        pool.model = self
        pool.loadSnapshotsFromDisk(ids: workspaces.flatMap(\.cards).map(\.id))
        pool.startRefreshTimer()
        monitor.pool = pool
        installEventMonitors()
        keepAliveTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkKeepAlive() }
        }
        for card in workspaces.flatMap(\.cards) { icons.ensure(card.url) }
        // 启动就开始加载当前工作区（不等窗口出现，后台启动时 onAppear 会推迟）
        Task { @MainActor in
            await LoginData.finishPending(keeping: Set(self.accounts.map(\.id)))
            await self.extensions.start(model: self)
            self.extensionsReady = true
            self.wakeCurrentWorkspace()
            // 调试：直接打开某个插件包的权限确认页（仍要手动点安装）
            if let path = ProcessInfo.processInfo.environment["PEEKBOARD_DEBUG_IMPORT"] {
                self.extensions.showManager = true
                await self.extensions.importPackage(URL(fileURLWithPath: path))
            }
        }
        if ProcessInfo.processInfo.environment["PEEKBOARD_DEBUG_SWITCH"] != nil, workspaces.count > 1 {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(8))
                Debug.log("---- auto switch to workspace 2")
                self.selectedWorkspaceID = self.workspaces[1].id
            }
        }
        if let idx = ProcessInfo.processInfo.environment["PEEKBOARD_DEBUG_OPEN"].flatMap(Int.init) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                Debug.log("---- auto open \(idx)")
                if idx < self.currentCards.count { self.openCard(self.currentCards[idx].id) }
                // PEEKBOARD_DEBUG_STAY：放大后停住不关（截图用）
                guard ProcessInfo.processInfo.environment["PEEKBOARD_DEBUG_STAY"] == nil else { return }
                try? await Task.sleep(for: .seconds(3))
                Debug.log("---- auto close")
                self.closeCard()
            }
        }
    }

    // MARK: 查询

    var currentWorkspace: Workspace? { workspaces.first { $0.id == selectedWorkspaceID } }
    var currentCards: [Card] { currentWorkspace?.cards ?? [] }
    func card(_ id: UUID) -> Card? { workspaces.lazy.flatMap(\.cards).first { $0.id == id } }
    func account(_ id: UUID) -> Account? { accounts.first { $0.id == id } }
    func cardCount(for accountID: UUID) -> Int {
        workspaces.flatMap(\.cards).filter { $0.accountID == accountID }.count
    }
    func groups(for cards: [Card]) -> [CardGroup] { CardGroup.make(cards) }

    struct AccountCardItem: Identifiable {
        let workspace: Workspace
        let card: Card
        var id: UUID { card.id }
    }
    func cardsUsing(_ accountID: UUID) -> [AccountCardItem] {
        workspaces.flatMap { ws in ws.cards.filter { $0.accountID == accountID }.map { AccountCardItem(workspace: ws, card: $0) } }
    }

    // MARK: 放大 / 缩回

    func openCard(_ id: UUID) {
        guard extensionsReady, openCardID == nil, let card = card(id) else { return }
        if card.isAsleep { setAsleep([id], false) } // 点击休眠的卡片：唤醒并进入
        let wasLive = pool.isLive(id)
        pool.wake(card)
        Task {
            if wasLive { await pool.snapshot(id) }
            withAnimation(Self.zoom, completionCriteria: .removed) {
                openCardID = id
            } completion: {
                // 动画完全结束后才换成实时网页
                if self.openCardID == id { self.showLive = true }
            }
        }
    }

    func closeCard() {
        guard let id = openCardID, showLive else { return }
        Task {
            await pool.snapshot(id)
            showLive = false
            settlingCardID = id
            withAnimation(Self.zoom, completionCriteria: .removed) {
                openCardID = nil
            } completion: {
                if self.settlingCardID == id { self.settlingCardID = nil }
            }
        }
    }

    /// 立即关闭放大的卡片（不播放动画），用于切换工作区、从侧边栏跳转
    func closeImmediately() {
        showLive = false
        openCardID = nil
        settlingCardID = nil
    }

    /// 从侧边栏跳到某张卡片：切到它的工作区并放大打开
    func jump(to id: UUID) {
        guard openCardID != id,
              let ws = workspaces.first(where: { $0.cards.contains { $0.id == id } }) else { return }
        if openCardID != nil { closeImmediately() }
        if selectedWorkspaceID != ws.id { selectedWorkspaceID = ws.id }
        Task {
            try? await Task.sleep(for: .milliseconds(80)) // 等卡片墙排好，放大动画才能从卡片位置开始
            openCard(id)
        }
    }

    /// 自动加载当前工作区（跳过用户手动休眠的卡片）
    func wakeCurrentWorkspace() {
        guard extensionsReady else { return }
        for card in currentCards.filter({ !$0.isAsleep }).prefix(pool.maxLive) { pool.wake(card) }
    }

    // MARK: 休眠 / 唤醒

    private func setAsleep(_ ids: Set<UUID>, _ asleep: Bool) {
        for w in workspaces.indices {
            for c in workspaces[w].cards.indices where ids.contains(workspaces[w].cards[c].id) {
                workspaces[w].cards[c].asleep = asleep ? true : nil
            }
        }
    }

    /// 休眠：释放网页（不再占内存和 CPU），卡片只显示网站图标
    func sleepCards(_ ids: [UUID]) {
        if let open = openCardID, ids.contains(open) { closeImmediately() }
        setAsleep(Set(ids), true)
        ids.forEach { pool.discard($0, deleteSnapshot: true) }
    }

    /// 唤醒：重新加载页面（已经在运行的不动）
    func wakeCards(_ ids: [UUID]) {
        guard extensionsReady else { return }
        setAsleep(Set(ids), false)
        ids.compactMap { card($0) }.filter { !pool.isLive($0.id) }.forEach { pool.wake($0) }
    }

    func wakeAllInCurrentWorkspace() { wakeCards(currentCards.map(\.id)) }
    func sleepAllInCurrentWorkspace() { sleepCards(currentCards.map(\.id)) }

    private func workspaceDidChange(from old: UUID?) {
        guard !isLoading else { return }
        if openCardID != nil {
            showLive = false
            openCardID = nil
        }
        // 离开的工作区：网页不马上休眠，开始计保活时间
        if let old, let ws = workspaces.first(where: { $0.id == old }),
           ws.cards.contains(where: { pool.isLive($0.id) }) {
            backgroundSince[old] = Date()
        }
        // 回到的工作区：取消计时
        if let id = selectedWorkspaceID { backgroundSince[id] = nil }
        wakeCurrentWorkspace()
    }

    // MARK: 保活

    func setKeepAlive(_ workspaceID: UUID, minutes: Int) {
        guard let i = workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        workspaces[i].keepAliveMinutes = minutes == Workspace.defaultKeepAlive ? nil : minutes
        Task { await checkKeepAlive() }
    }

    /// 后台工作区还剩多少秒进入休眠；不在保活中返回 nil，永不休眠返回 .infinity
    func keepAliveRemaining(_ workspaceID: UUID, now: Date = Date()) -> TimeInterval? {
        guard let since = backgroundSince[workspaceID],
              let ws = workspaces.first(where: { $0.id == workspaceID }) else { return nil }
        if ws.keepAlive < 0 { return .infinity }
        return max(0, Double(ws.keepAlive * 60) - now.timeIntervalSince(since))
    }

    /// 到点的后台工作区：把还没休眠的网页都休眠（正在播放音视频的先跳过，下次再看）
    func checkKeepAlive() async {
        for (wsID, _) in backgroundSince {
            guard wsID != selectedWorkspaceID,
                  let ws = workspaces.first(where: { $0.id == wsID }) else { backgroundSince[wsID] = nil; continue }
            guard let remaining = keepAliveRemaining(wsID), remaining <= 0 else { continue }
            var toSleep: [UUID] = []
            var stillPlaying = false
            for card in ws.cards where !card.isAsleep {
                if await pool.isPlaying(card.id) { stillPlaying = true } else { toSleep.append(card.id) }
            }
            // 等待期间用户可能已经切回这个工作区
            guard selectedWorkspaceID != wsID, backgroundSince[wsID] != nil else { continue }
            if !toSleep.isEmpty { sleepCards(toSleep) }
            Debug.log("keep-alive: \(ws.name) slept \(toSleep.count), stillPlaying=\(stillPlaying)")
            if !stillPlaying { backgroundSince[wsID] = nil }
        }
    }

    // MARK: 编辑

    @discardableResult
    func addAccount(named name: String) -> Account {
        let acc = Account(name: name, colorIndex: accounts.count)
        accounts.append(acc)
        return acc
    }

    func addCard(title: String, url: URL, accountID: UUID) {
        guard let wsIndex = workspaces.firstIndex(where: { $0.id == selectedWorkspaceID }) else { return }
        let card = Card(title: title, url: url, accountID: accountID)
        workspaces[wsIndex].cards.append(card)
        icons.ensure(url)
        pool.wake(card)
    }

    func deleteCard(_ id: UUID) {
        pool.discard(id, deleteSnapshot: true)
        for i in workspaces.indices { workspaces[i].cards.removeAll { $0.id == id } }
    }

    func moveCard(_ id: UUID, before target: UUID) {
        guard let wsIndex = workspaces.firstIndex(where: { $0.id == selectedWorkspaceID }) else { return }
        var cards = workspaces[wsIndex].cards
        guard let from = cards.firstIndex(where: { $0.id == id }),
              let to = cards.firstIndex(where: { $0.id == target }), from != to else { return }
        let c = cards.remove(at: from)
        cards.insert(c, at: to)
        workspaces[wsIndex].cards = cards
    }

    // MARK: 账号管理

    func updateAccount(_ id: UUID, name: String, colorIndex: Int) {
        guard let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[i].name = name
        accounts[i].colorIndex = colorIndex
    }

    /// 退出登录：清空这个账号的登录数据，但保留它的窗口（之后重新加载、重新登录）
    func signOut(_ id: UUID) {
        let items = cardsUsing(id)
        if let open = openCardID, items.contains(where: { $0.card.id == open }) { closeImmediately() }
        items.forEach { pool.discard($0.card.id, deleteSnapshot: true) }
        extensions.releaseAccount(id)
        pool.forgetStore(id)
        Task {
            await LoginData.clear(id)
            for item in items where item.workspace.id == selectedWorkspaceID && !item.card.isAsleep {
                pool.wake(item.card)
            }
        }
    }

    /// 删除账号：先释放所有用它的网页，再删掉它的整份登录数据。
    func deleteAccount(_ id: UUID) {
        let ids = workspaces.flatMap(\.cards).filter { $0.accountID == id }.map(\.id)
        ids.forEach { deleteCard($0) }
        accounts.removeAll { $0.id == id }
        extensions.releaseAccount(id)
        extensions.accountDeleted(id)
        pool.forgetStore(id)
        Task {
            await LoginData.erase(id)
        }
    }

    func addWorkspace(name: String, symbol: String, iconFile: String?) {
        let ws = Workspace(name: name, symbol: symbol, cards: [], iconFile: iconFile)
        workspaces.append(ws)
        selectedWorkspaceID = ws.id
    }

    func updateWorkspace(_ id: UUID, name: String, symbol: String, iconFile: String?) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }) else { return }
        if let old = workspaces[i].iconFile, old != iconFile { icons.removeWorkspaceIcon(old) }
        workspaces[i].name = name
        workspaces[i].symbol = symbol
        workspaces[i].iconFile = iconFile
    }

    func deleteWorkspace(_ id: UUID) {
        guard workspaces.count > 1, let ws = workspaces.first(where: { $0.id == id }) else { return }
        ws.cards.forEach { pool.discard($0.id, deleteSnapshot: true) }
        backgroundSince[id] = nil
        if let file = ws.iconFile { icons.removeWorkspaceIcon(file) }
        workspaces.removeAll { $0.id == id }
        if selectedWorkspaceID == id { selectedWorkspaceID = workspaces.first?.id }
    }

    // MARK: 键盘与手势

    private func installEventMonitors() {
        // Esc：回到墙面（网页视频全屏时交给网页自己处理）
        let key = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            let hasSheet = event.window?.attachedSheet != nil
            let consumed: Bool = MainActor.assumeIsolated {
                guard let self, !hasSheet, let id = self.openCardID else { return false }
                if let wv = self.pool.liveView(id), wv.fullscreenState != .notInFullscreen { return false }
                self.closeCard()
                return true
            }
            return consumed ? nil : event
        }
        // 双指捏合（缩小）：回到墙面
        let pinch = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            let phase = event.phase, delta = event.magnification
            MainActor.assumeIsolated {
                guard let self, self.openCardID != nil else { return }
                switch phase {
                case .began: self.pinchTotal = 0
                case .changed: self.pinchTotal += delta
                case .ended, .cancelled:
                    if self.pinchTotal < -0.25 { self.closeCard() }
                    self.pinchTotal = 0
                default: break
                }
            }
            return event
        }
        monitors = [key as Any, pinch as Any]
    }

    // MARK: 持久化

    private func load() {
        if let data = try? Data(contentsOf: Storage.libraryURL),
           let file = try? JSONDecoder().decode(LibraryFile.self, from: data) {
            accounts = file.accounts
            workspaces = file.workspaces
        } else {
            let file = LibraryFile.makeDefault()
            accounts = file.accounts
            workspaces = file.workspaces
        }
    }

    private func save() {
        guard !isLoading else { return }
        let file = LibraryFile(accounts: accounts, workspaces: workspaces)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(file) {
            try? data.write(to: Storage.libraryURL, options: .atomic)
        }
    }
}
