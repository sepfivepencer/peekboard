import SwiftUI
import UniformTypeIdentifiers

// MARK: - 插件管理

struct ExtensionManagerView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ExtensionStore
    @Environment(\.dismiss) private var dismiss
    @State private var choosing = false
    @State private var removing: InstalledExtension?

    var body: some View {
        // 权限确认直接替换面板内容，不叠第二层弹窗（两层同时出现时系统会丢掉一层）
        if let pending = store.pending {
            ExtensionReviewSheet(pending: pending)
        } else {
            manager
        }
    }

    private var manager: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("插件").font(.title3.weight(.semibold))
                Spacer()
                if store.importing { ProgressView().controlSize(.small) }
                if ExtensionStore.isSupported {
                    Button("导入插件…") { choosing = true }.disabled(store.importing)
                }
            }

            if !ExtensionStore.isSupported {
                empty("插件需要 macOS 15.4 或更新版本", "升级系统后就能在这里导入。其他功能不受影响。")
            } else if store.list.isEmpty {
                empty("还没有插件", "可以导入标准的浏览器插件：解压后的文件夹，或 .zip 压缩包。")
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(store.list) { ext in
                            row(ext)
                            Divider()
                        }
                    }
                }
                // 固定高度：弹窗会把没有固定高度的滚动区压成零
                .frame(height: min(340, CGFloat(store.list.count) * 58))
            }

            if let error = store.importError {
                Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            if !store.needsReload.isEmpty {
                HStack {
                    Text("已经打开的网页可能要刷新才会完全生效。刷新会丢失没提交的内容。").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("刷新这些网页") { store.reloadAffected() }
                }
            }
            HStack {
                Text("插件能读取它生效的网页，只安装你信任的。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder, .zip]) { result in
            guard case .success(let url) = result else { return }
            Task { await store.importPackage(url) }
        }
        .confirmationDialog(
            "删除插件“\(removing?.name ?? "")”？",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除插件和它的数据", role: .destructive) { if let r = removing { store.remove(r.id) } }
        } message: {
            Text("它在所有账号里保存的设置也会一起删除。")
        }
    }

    private func empty(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "puzzlepiece.extension").font(.system(size: 30)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }

    private func row(_ ext: InstalledExtension) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                ExtensionIcon(image: store.icon(ext.id), size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(ext.name).lineLimit(1)
                        Text(ext.version).font(.caption).foregroundStyle(.tertiary)
                    }
                    Text(ext.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(ext.summary)
                }
                Spacer(minLength: 8)
                accountMenu(ext)
                if store.hasOptions(ext.id) {
                    Button { dismiss(); store.openOptions(ext.id) } label: { Image(systemName: "gearshape") }
                        .buttonStyle(.borderless).help("打开插件的设置页").disabled(!ext.enabled)
                        .accessibilityLabel("\(ext.name) 设置")
                }
                Button { removing = ext } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("删除插件")
                    .accessibilityLabel("删除 \(ext.name)")
                Toggle("启用 \(ext.name)", isOn: Binding(get: { ext.enabled }, set: { store.setEnabled(ext.id, $0) }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            ForEach(store.errors[ext.id] ?? [], id: \.self) {
                Text($0).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 8)
    }

    /// 在哪些账号生效
    private func accountMenu(_ ext: InstalledExtension) -> some View {
        Menu(ext.accountIDs.map { "\($0.count) 个账号" } ?? "所有账号") {
            Toggle("所有账号", isOn: Binding(
                get: { ext.accountIDs == nil },
                set: { store.setAccounts(ext.id, $0 ? nil : model.accounts.map(\.id)) }))
            Divider()
            ForEach(model.accounts) { acc in
                Toggle(acc.name, isOn: Binding(
                    get: { ext.accountIDs?.contains(acc.id) ?? true },
                    set: { on in
                        var ids = Set(ext.accountIDs ?? model.accounts.map(\.id))
                        if on { ids.insert(acc.id) } else { ids.remove(acc.id) }
                        store.setAccounts(ext.id, model.accounts.map(\.id).filter(ids.contains))
                    }))
            }
        }
        .fixedSize()
        .help("在哪些账号的网页里生效")
    }
}

struct ExtensionIcon: View {
    let image: NSImage?
    let size: CGFloat
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit) }
            else { Image(systemName: "puzzlepiece.extension").resizable().aspectRatio(contentMode: .fit).foregroundStyle(.secondary) }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 安装前确认权限

struct ExtensionReviewSheet: View {
    let pending: PendingExtension
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ExtensionStore
    @State private var allAccounts: Bool
    @State private var chosen: Set<UUID>

    init(pending: PendingExtension) {
        self.pending = pending
        // 更新插件时沿用原来的账号设置
        _allAccounts = State(initialValue: pending.replacing?.accountIDs == nil)
        _chosen = State(initialValue: Set(pending.replacing?.accountIDs ?? []))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ExtensionIcon(image: pending.icon, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pending.replacing == nil ? "安装“\(pending.name)”？" : "更新“\(pending.name)”？")
                        .font(.title3.weight(.semibold))
                    Text(pending.replacing.map { "版本 \($0.version) → \(pending.version)" } ?? "版本 \(pending.version)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !pending.summary.isEmpty {
                Text(pending.summary).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    section("它可以访问的网站") {
                        if pending.allSites {
                            Label("所有网站：能读取和修改你打开的任何网页，包括邮件和已登录的页面", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        } else if pending.patterns.isEmpty {
                            Text("不主动访问任何网站")
                        } else {
                            ForEach(pending.patterns, id: \.self) { Text($0).font(.callout.monospaced()) }
                        }
                    }
                    section("它可以做的事") {
                        if pending.permissions.isEmpty { Text("没有申请其他权限") }
                        ForEach(pending.permissions, id: \.self) { Text("• \(ExtensionPermissionText.label($0))") }
                    }
                    if !pending.unsupported.isEmpty {
                        section("不支持的功能") {
                            Text("它还要用 \(pending.unsupported.joined(separator: "、"))，WebKit 没有这些功能，所以插件可能有一部分用不了。")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !pending.warnings.isEmpty {
                        section("WebKit 的提示") {
                            ForEach(pending.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // 必须固定高度：弹窗会把滚动区压成零，用户就看不到权限了
            .frame(height: 230)

            section("在哪些账号生效") {
                Picker("在哪些账号生效", selection: $allAccounts) {
                    Text("所有账号").tag(true)
                    Text("只在选中的账号").tag(false)
                }
                .pickerStyle(.radioGroup).labelsHidden()
                if !allAccounts {
                    ForEach(model.accounts) { acc in
                        Toggle(acc.name, isOn: Binding(
                            get: { chosen.contains(acc.id) },
                            set: { if $0 { chosen.insert(acc.id) } else { chosen.remove(acc.id) } }))
                            .padding(.leading, 20)
                    }
                }
            }

            HStack {
                if !allAccounts && chosen.isEmpty {
                    Text("至少选一个账号").font(.caption).foregroundStyle(.red)
                }
                Spacer()
                Button("取消") { store.cancelPending() }.keyboardShortcut(.cancelAction)
                Button(pending.replacing == nil ? "同意并安装" : "同意并更新") {
                    let ids = allAccounts ? nil : model.accounts.map(\.id).filter(chosen.contains)
                    Task { await store.confirmPending(accountIDs: ids) }
                }
                .disabled(!allAccounts && chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .interactiveDismissDisabled() // 只能用按钮离开，保证临时文件被清掉
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            content()
        }
    }
}

// MARK: - 工具栏上的插件按钮

struct ExtensionToolbarButtons: View {
    let card: Card
    @EnvironmentObject var store: ExtensionStore
    /// 工具栏位置有限，其余的收进菜单
    private static let visibleCount = 5

    var body: some View {
        let buttons = store.buttons(for: card)
        HStack(spacing: 2) {
            ForEach(buttons.prefix(Self.visibleCount)) { button($0) }
            if buttons.count > Self.visibleCount {
                Menu {
                    ForEach(buttons.dropFirst(Self.visibleCount)) { b in
                        Button(b.badge.isEmpty ? b.label : "\(b.label)（\(b.badge)）") { store.press(b.id, card: card) }
                            .disabled(!b.enabled)
                    }
                } label: { Image(systemName: "chevron.down") }
                .menuIndicator(.hidden).fixedSize().help("更多插件")
            }
        }
    }

    private func button(_ b: ExtensionButton) -> some View {
        Button { store.press(b.id, card: card) } label: {
            ExtensionIcon(image: b.icon, size: 18)
                .overlay(alignment: .bottomTrailing) {
                    if !b.badge.isEmpty {
                        Text(b.badge).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 3).background(.red, in: Capsule())
                            .fixedSize().offset(x: 6, y: 4)
                    }
                }
                .padding(.horizontal, 3)
        }
        .disabled(!b.enabled)
        .help(b.label)
        .accessibilityLabel(b.badge.isEmpty ? b.label : "\(b.label)，\(b.badge)")
        .background(PopoverAnchor(id: b.id, store: store))
    }
}

/// 记住按钮在窗口里的位置，插件的弹窗从这里弹出
private struct PopoverAnchor: NSViewRepresentable {
    let id: UUID
    let store: ExtensionStore

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        if #available(macOS 15.4, *) { store.engine?.setAnchor(view, for: id) }
    }
}
