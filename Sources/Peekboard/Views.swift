import Combine
import SwiftUI
import WebKit

// MARK: - 根视图

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            WallArea()
        }
        .onAppear { model.wakeCurrentWorkspace() }
    }
}

// MARK: - 卡片墙 + 放大层

struct AddRequest: Identifiable {
    let id = UUID()
    var title = ""
    var url = ""
    var accountID: UUID?
    var newAccount = true
}

struct WallArea: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pool: WebViewPool
    @Namespace private var ns
    @State private var addRequest: AddRequest?
    @State private var testResult: SnapshotTestResult?
    @State private var selecting = false
    @AppStorage("showResources") private var showResources = false
    @AppStorage("showHUD") private var showHUD = true
    @EnvironmentObject var monitor: ResourceMonitor
    @EnvironmentObject var extensions: ExtensionStore
    @State private var selected: Set<UUID> = []

    private let columns = [GridItem(.adaptive(minimum: 240, maximum: 380), spacing: 20)]

    var body: some View {
        ZStack {
            ScrollView {
                wall
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: max(200, model.pageSize.height - 60), alignment: .topLeading)
                    .contentShape(Rectangle())
                    .contextMenu { wallMenu } // 右键空白处
                if showHUD {
                    HUD().padding(.horizontal, 24).padding(.bottom, 20)
                }
            }
            .allowsHitTesting(model.openCardID == nil)

            if let id = model.openCardID, let card = model.card(id) {
                OpenCardView(card: card, ns: ns)
                    .zIndex(1)
            }
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { model.updatePageSize(g.size) }
                .onChange(of: g.size) { _, size in model.updatePageSize(size) }
        })
        .navigationTitle(model.currentWorkspace?.name ?? "Peekboard")
        .toolbar { toolbar }
        .sheet(item: $addRequest) { AddCardSheet(request: $0) }
        .sheet(item: $testResult) { SnapshotTestSheet(result: $0) }
        .sheet(isPresented: $extensions.showManager) { ExtensionManagerView() }
        .onAppear { monitor.setActive(showResources || showHUD) }
        .onChange(of: showResources) { monitor.setActive(showResources || showHUD) }
        .onChange(of: showHUD) { monitor.setActive(showResources || showHUD) }
        .inspector(isPresented: $showResources) {
            ResourcePanel()
                .inspectorColumnWidth(min: 280, ideal: 320, max: 440)
        }
        .onChange(of: model.selectedWorkspaceID) { selecting = false; selected = [] }
    }

    /// 同一网站的卡片排在一起，行首显示网站图标；只有一张的归到"其他"
    @ViewBuilder private var wall: some View {
        let groups = model.groups(for: model.currentCards)
        let showHeaders = !groups.isEmpty && !(groups.count == 1 && groups[0].isOther)
        VStack(alignment: .leading, spacing: 28) {
            ForEach(groups) { group in
                HStack(alignment: .top, spacing: 16) {
                    if showHeaders { GroupHeader(group: group).frame(width: 64) }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                        ForEach(group.cards) { card in tile(card) }
                        if group.id == groups.last?.id { AddTile { addRequest = AddRequest() } }
                    }
                }
            }
            if groups.isEmpty {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                    AddTile { addRequest = AddRequest() }
                }
            }
        }
    }

    private func tile(_ card: Card) -> some View {
        CardTile(card: card, ns: ns, selecting: selecting, isSelected: selected.contains(card.id),
                 onTap: {
                     if selecting {
                         if selected.contains(card.id) { selected.remove(card.id) } else { selected.insert(card.id) }
                     } else {
                         model.openCard(card.id)
                     }
                 },
                 onAddRequest: { addRequest = $0 })
    }

    private var extensionsButton: some View {
        Button { extensions.showManager = true } label: { Label("插件", systemImage: "puzzlepiece.extension") }
            .help("导入和管理插件")
    }

    private var resourcesToggle: some View {
        Toggle(isOn: $showResources) {
            Label("资源占用", systemImage: "gauge.with.dots.needle.33percent")
        }
        .help("显示每个网页的内存和 CPU")
    }

    @ViewBuilder private var wallMenu: some View {
        Button("一键唤醒所有") { model.wakeAllInCurrentWorkspace() }
        Button("全部休眠") { model.sleepAllInCurrentWorkspace() }
        if let id = model.selectedWorkspaceID {
            KeepAliveMenu(workspaceID: id)
        }
        Divider()
        Button("选择…") { selecting = true; selected = [] }
        Button("添加网站…") { addRequest = AddRequest() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let id = model.openCardID, let card = model.card(id) {
            ToolbarItemGroup(placement: .navigation) {
                Button { pool.goBack(id) } label: { Label("后退", systemImage: "chevron.left") }
                Button { pool.goForward(id) } label: { Label("前进", systemImage: "chevron.right") }
                Button { pool.reload(id) } label: { Label("刷新", systemImage: "arrow.clockwise") }
            }
            ToolbarItem(placement: .principal) {
                HStack(spacing: 6) {
                    SiteIcon(url: card.url, size: 16)
                    if let acc = model.account(card.accountID) {
                        Text(acc.name)
                            .font(.caption.weight(.medium))
                            .fixedSize()
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(acc.color.opacity(0.18), in: Capsule())
                            .foregroundStyle(acc.color)
                    }
                    Text(pool.titles[id].flatMap { $0.isEmpty ? nil : $0 } ?? card.title)
                        .lineLimit(1).frame(maxWidth: 360)
                }
            }
            if !extensions.buttons(for: card).isEmpty {
                ToolbarItem(placement: .primaryAction) { ExtensionToolbarButtons(card: card) }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                extensionsButton
                Button {
                    Task { testResult = await pool.snapshotTest(id) }
                } label: { Label("截图测试", systemImage: "camera.viewfinder") }
                .help("截一张图，看看是不是黑屏（检验 DRM 视频）")
                Button { model.closeCard() } label: { Label("回到墙面", systemImage: "square.grid.2x2") }
                    .help("回到墙面（Esc 或双指捏合）")
                resourcesToggle
            }
        } else if selecting {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("唤醒所选（\(selected.count)）") {
                    model.wakeCards(Array(selected)); selecting = false; selected = []
                }
                .disabled(selected.isEmpty)
                Button("休眠所选（\(selected.count)）") {
                    model.sleepCards(Array(selected)); selecting = false; selected = []
                }
                .disabled(selected.isEmpty)
                Button("全选") { selected = Set(model.currentCards.map(\.id)) }
                Button("完成") { selecting = false; selected = [] }
                    .keyboardShortcut(.cancelAction)
                resourcesToggle
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { addRequest = AddRequest() } label: { Label("添加网站", systemImage: "plus") }
                Button { selecting = true; selected = [] } label: { Label("选择", systemImage: "checkmark.circle") }
                    .help("选择多个窗口，一起唤醒或休眠")
                extensionsButton
                resourcesToggle
            }
        }
    }
}

/// 分组行首：同站分组显示网站图标和数量；"其他"组显示通用图标
struct GroupHeader: View {
    let group: CardGroup

    var body: some View {
        VStack(spacing: 6) {
            if let url = group.siteURL {
                SiteIcon(url: url, size: 40)
                Text(group.cards.first?.title ?? url.siteKey).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.tail)
                    .help(url.siteKey)
            } else {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 40)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text("其他").font(.caption2).foregroundStyle(.secondary)
            }
            Text("\(group.cards.count)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 6)
    }
}

// MARK: - 卡片

struct CardTile: View {
    let card: Card
    let ns: Namespace.ID
    let selecting: Bool
    let isSelected: Bool
    let onTap: () -> Void
    let onAddRequest: (AddRequest) -> Void
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pool: WebViewPool
    @State private var hovering = false

    var body: some View {
        let isOpen = model.openCardID == card.id
        let account = model.account(card.accountID)

        VStack(alignment: .leading, spacing: 8) {
            // 固定比例的框（= 放大后网页区域的比例），内容只能填满它，不能撑大它
            Color.clear
                .aspectRatio(model.pageSize.width / model.pageSize.height, contentMode: .fit)
                .overlay {
                    if !isOpen {
                        TileContent(card: card, allowLive: model.settlingCardID != card.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .matchedGeometryEffect(id: card.id, in: ns)
                    }
                }
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(borderColor, lineWidth: (hovering || isSelected) ? 2 : 0.5)
                    .opacity(isOpen ? 0 : 1)
            }
            .overlay(alignment: .topTrailing) { badges.padding(8).opacity(isOpen ? 0 : 1) }
            .overlay(alignment: .topLeading) {
                if selecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.white)
                        .background(Circle().fill(.black.opacity(0.35)).padding(2))
                        .padding(8)
                }
            }

            HStack(spacing: 6) {
                Circle().fill(account?.color ?? .gray).frame(width: 8, height: 8)
                Text(card.title).font(.callout.weight(.medium)).lineLimit(1)
                Text(account?.name ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                statusLabel
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onTap)
        // 辅助功能：整张卡片是一个按钮（缩略图里的网页内容不暴露给 VoiceOver）
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(card.title)，\(account?.name ?? "")，\(card.isAsleep ? "已休眠" : "")")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onTap)
        .accessibilityAction(named: card.isAsleep ? "唤醒" : "休眠") {
            if card.isAsleep { model.wakeCards([card.id]) } else { model.sleepCards([card.id]) }
        }
        .draggable(card.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let s = items.first, let id = UUID(uuidString: s) else { return false }
            withAnimation(.snappy) { model.moveCard(id, before: card.id) }
            return true
        }
        .contextMenu {
            if card.isAsleep {
                Button("唤醒") { model.wakeCards([card.id]) }
            } else {
                Button("让它休眠") { model.sleepCards([card.id]) }
                Button("刷新") { pool.reload(card.id) }.disabled(!pool.isLive(card.id))
            }
            Button("用另一个账号再添加一份…") {
                onAddRequest(AddRequest(title: card.title, url: card.url.absoluteString, accountID: nil, newAccount: true))
            }
            Divider()
            Button("删除卡片", role: .destructive) { model.deleteCard(card.id) }
        }
    }

    private var borderColor: Color {
        if isSelected { return .accentColor }
        return hovering ? .accentColor : Color.primary.opacity(0.12)
    }

    @ViewBuilder private var badges: some View {
        HStack(spacing: 4) {
            if let n = pool.unreadCount(card.id), n > 0 {
                Text("\(n)").font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.red, in: Capsule())
            }
            if pool.drmBlank.contains(card.id) {
                Text("DRM 截图黑屏").font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
    }

    @ViewBuilder private var statusLabel: some View {
        if card.isAsleep {
            Label("休眠", systemImage: "moon.zzz.fill").font(.caption2).foregroundStyle(.secondary)
        } else {
            switch pool.status[card.id] ?? .sleeping {
            case .live:
                Label("实时", systemImage: "circle.fill").font(.caption2).foregroundStyle(.green)
            case .playing:
                Label("播放中", systemImage: "play.fill").font(.caption2).foregroundStyle(.orange)
            case .sleeping:
                Label("未加载", systemImage: "pause.circle").font(.caption2).foregroundStyle(.secondary)
                    .help("还没加载（超过自动加载的数量）；点开就会加载")
            }
        }
    }
}

/// 卡片里显示什么：休眠 → 网站图标；否则 实时网页 > 截图 > 占位
struct TileContent: View {
    let card: Card
    let allowLive: Bool
    @EnvironmentObject var pool: WebViewPool
    @EnvironmentObject var model: AppModel

    var body: some View {
        if card.isAsleep {
            Placeholder(card: card, color: model.account(card.accountID)?.color ?? .gray, asleep: true)
        } else if allowLive, let wv = pool.liveView(card.id) {
            WebViewHost(webView: wv, thumbnail: true, pageSize: model.pageSize)
        } else if let img = pool.snapshots[card.id] {
            FillImage(image: img)
                .overlay {
                    if pool.status[card.id] == .sleeping {
                        Color.black.opacity(0.18)
                    }
                }
        } else {
            Placeholder(card: card, color: model.account(card.accountID)?.color ?? .gray)
        }
    }
}

/// 填满并裁剪的图片，大小完全由外面决定
struct FillImage: View {
    let image: NSImage
    var body: some View {
        Color.clear
            .overlay(alignment: .top) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            }
            .clipped()
    }
}

/// 没有网页内容时的卡片：网站图标居中（休眠时也用它）
struct Placeholder: View {
    let card: Card
    let color: Color
    var asleep = false

    var body: some View {
        ZStack {
            color.opacity(asleep ? 0.08 : 0.15)
            VStack(spacing: 10) {
                SiteIcon(url: card.url, size: 56)
                    .opacity(asleep ? 0.75 : 1)
                if asleep {
                    Text("已休眠 · 点击唤醒").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct AddTile: View {
    let action: () -> Void
    @EnvironmentObject var model: AppModel
    @State private var hovering = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                .foregroundStyle(hovering ? Color.accentColor : Color.secondary.opacity(0.5))
                .aspectRatio(model.pageSize.width / model.pageSize.height, contentMode: .fit)
                .overlay { Image(systemName: "plus").font(.title).foregroundStyle(.secondary) }
            Text("添加网站").font(.callout).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: action)
    }
}

// MARK: - 放大后的网页

struct OpenCardView: View {
    let card: Card
    let ns: Namespace.ID
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pool: WebViewPool

    var body: some View {
        // 底层矩形决定大小；内容只叠在上面，填充模式的截图不会把布局撑大
        Rectangle().fill(.background)
            .overlay {
                if model.showLive, let wv = pool.liveView(card.id) {
                    // 固定为页面尺寸，不跟随动画帧变化，避免网页反复重新排版
                    WebViewHost(webView: wv, thumbnail: false, pageSize: model.pageSize)
                        .frame(width: model.pageSize.width, height: model.pageSize.height)
                } else if let img = pool.snapshots[card.id] {
                    FillImage(image: img)
                } else {
                    Placeholder(card: card, color: model.account(card.accountID)?.color ?? .gray)
                }
            }
        .clipShape(RoundedRectangle(cornerRadius: model.showLive ? 0 : 10))
        .matchedGeometryEffect(id: card.id, in: ns)
    }
}

// MARK: - 底部状态栏（验证用）

struct HUD: View {
    @EnvironmentObject var pool: WebViewPool
    @EnvironmentObject var monitor: ResourceMonitor
    @AppStorage("showHUD") private var showHUD = true

    var body: some View {
        HStack(spacing: 16) {
            Stepper("进入工作区自动加载：\(pool.maxLive) 个", value: $pool.maxLive, in: 1...16)
                .fixedSize()
                .help("其余的网页点开才加载")
            Text("运行中的网页：\(pool.liveCount) 个")
            Text("总内存 \(ResourcePanel.formatMB(monitor.total.memoryMB)) · CPU \(Int(monitor.total.cpu.rounded()))%")
                .help("含所有网页进程；点右上角“资源占用”看每个网页")
            Spacer()
            Text("Esc / 捏合回到墙面 · 右键空白处一键唤醒 · ⌃1–9 切换工作区")
            Button { showHUD = false } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .help("关闭底部仪表盘（菜单“显示”里可重新打开，⌥⌘D）")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
