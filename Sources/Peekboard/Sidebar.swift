import SwiftUI

/// 侧边栏：工作区（点开预览里面的网站，点网站直接进入）+ 账号（点击管理）
struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @State private var expanded: Set<UUID> = []
    @State private var editingWorkspace: WorkspaceEditRequest?
    @State private var editingAccount: Account?
    @State private var deletingWorkspace: Workspace?

    enum Item: Hashable {
        case workspace(UUID)
        case card(UUID)
    }

    /// 点工作区 = 切换并展开预览；点预览里的网站 = 跳过去并放大打开
    private var selection: Binding<Item?> {
        Binding(
            get: { model.selectedWorkspaceID.map(Item.workspace) },
            set: { item in
                switch item {
                case .workspace(let id):
                    model.selectedWorkspaceID = id
                    withAnimation(.snappy) { _ = expanded.insert(id) }
                case .card(let id):
                    model.jump(to: id)
                case nil:
                    break
                }
            }
        )
    }

    var body: some View {
        List(selection: selection) {
            Section("工作区") {
                ForEach(Array(model.workspaces.enumerated()), id: \.element.id) { index, ws in
                    DisclosureGroup(isExpanded: expandedBinding(ws.id)) {
                        let cards = model.groups(for: ws.cards).flatMap(\.cards)
                        if cards.isEmpty {
                            Text("还没有网站").font(.caption).foregroundStyle(.tertiary)
                        }
                        ForEach(cards) { card in
                            previewRow(card)
                                .tag(Item.card(card.id))
                        }
                    } label: {
                        workspaceRow(ws, index: index)
                            .tag(Item.workspace(ws.id))
                            .contextMenu {
                                Button("编辑名称和图标…") { editingWorkspace = WorkspaceEditRequest(workspaceID: ws.id) }
                                KeepAliveMenu(workspaceID: ws.id)
                                Button("删除工作区…", role: .destructive) { deletingWorkspace = ws }
                                    .disabled(model.workspaces.count <= 1)
                            }
                    }
                }
            }
            Section("账号（点击管理）") {
                ForEach(model.accounts) { acc in
                    Button { editingAccount = acc } label: {
                        HStack(spacing: 8) {
                            Circle().fill(acc.color).frame(width: 8, height: 8)
                            Text(acc.name)
                            Spacer()
                            Text("\(model.cardCount(for: acc.id))").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .selectionDisabled()
                    .contextMenu {
                        Button("管理账号…") { editingAccount = acc }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { editingWorkspace = WorkspaceEditRequest(workspaceID: nil) } label: {
                Label("新工作区", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .onAppear { if let id = model.selectedWorkspaceID { expanded.insert(id) } }
        .sheet(item: $editingWorkspace) { req in
            WorkspaceEditor(workspace: req.workspaceID.flatMap { id in model.workspaces.first { $0.id == id } })
        }
        .sheet(item: $editingAccount) { AccountEditor(account: $0) }
        .confirmationDialog(
            "删除工作区“\(deletingWorkspace?.name ?? "")”？",
            isPresented: Binding(get: { deletingWorkspace != nil }, set: { if !$0 { deletingWorkspace = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除工作区和它的 \(deletingWorkspace?.cards.count ?? 0) 个窗口", role: .destructive) {
                if let ws = deletingWorkspace { model.deleteWorkspace(ws.id) }
            }
        } message: {
            Text("账号和登录数据会保留。")
        }
    }

    private func expandedBinding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }

    private func workspaceRow(_ ws: Workspace, index: Int) -> some View {
        HStack(spacing: 8) {
            WorkspaceIconView(workspace: ws, size: 18)
            Text(ws.name).lineLimit(1)
            // 已离开但还在保活：显示倒计时
            TimelineView(.periodic(from: .now, by: 10)) { ctx in
                if let r = model.keepAliveRemaining(ws.id, now: ctx.date) {
                    Text(r.isInfinite ? "后台运行" : r <= 0 ? "即将休眠" : "\(Int((r / 60).rounded(.up))) 分钟后休眠")
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .help("离开这个工作区后，网页还在后台运行；到点自动休眠。右键可改保活时间")
                }
            }
            Spacer()
            Text("\(ws.cards.count)").font(.caption).foregroundStyle(.secondary)
            if index < 9 {
                Text("⌃\(index + 1)").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func previewRow(_ card: Card) -> some View {
        HStack(spacing: 7) {
            SiteIcon(url: card.url, size: 16)
            Text(card.title).lineLimit(1)
            if let acc = model.account(card.accountID) {
                Text(acc.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if card.isAsleep {
                Image(systemName: "moon.zzz.fill").font(.caption2).foregroundStyle(.tertiary)
                    .help("已休眠，点击唤醒并进入")
            }
        }
        .opacity(card.isAsleep ? 0.7 : 1)
    }
}

struct WorkspaceEditRequest: Identifiable {
    let id = UUID()
    /// nil = 新建
    let workspaceID: UUID?
}

/// 右键菜单里的"离开后保活时间"
struct KeepAliveMenu: View {
    let workspaceID: UUID
    @EnvironmentObject var model: AppModel

    var body: some View {
        let current = model.workspaces.first { $0.id == workspaceID }?.keepAlive ?? Workspace.defaultKeepAlive
        Picker("离开后保活时间", selection: Binding(
            get: { current },
            set: { model.setKeepAlive(workspaceID, minutes: $0) }
        )) {
            ForEach(KeepAlive.options, id: \.minutes) { opt in
                Text(opt.label).tag(opt.minutes)
            }
        }
    }
}
