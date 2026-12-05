import SwiftUI
import UniformTypeIdentifiers

// MARK: - 添加网站

struct AddCardSheet: View {
    enum Choice: Hashable { case existing(UUID), new }

    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var url: String
    @State private var choice: Choice
    @State private var newAccountName = ""
    @State private var error: String?

    init(request: AddRequest) {
        _title = State(initialValue: request.title)
        _url = State(initialValue: request.url)
        if !request.newAccount, let id = request.accountID {
            _choice = State(initialValue: .existing(id))
        } else {
            _choice = State(initialValue: .new)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加网站").font(.title3.weight(.semibold))
            Form {
                TextField("名称", text: $title, prompt: Text("Netflix"))
                TextField("网址", text: $url, prompt: Text("https://www.netflix.com"))
                Picker("账号", selection: $choice) {
                    ForEach(model.accounts) { acc in
                        Text(acc.name).tag(Choice.existing(acc.id))
                    }
                    Divider()
                    Text("新账号（全新的独立登录）").tag(Choice.new)
                }
                if choice == .new {
                    TextField("新账号名称", text: $newAccountName, prompt: Text("例如：\(title.isEmpty ? "Gmail" : title)·工作"))
                }
            }
            Text("同一个账号的卡片共用登录状态（比如 Gmail 和 Google 文档用同一个 Google 账号）。选“新账号”就是一份全新的、和其他卡片完全隔离的登录，可以在同一个网站登录另一个账号。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("添加") { submit() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onChange(of: title) { error = nil }
        .onChange(of: url) { error = nil }
    }

    private func submit() {
        let name = title.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { error = "请填写名称"; return }
        var raw = url.trimmingCharacters(in: .whitespaces)
        if !raw.contains("://") { raw = "https://" + raw }
        guard let parsed = URL(string: raw), parsed.host != nil else { error = "网址格式不对"; return }

        let accountID: UUID
        switch choice {
        case .existing(let id):
            accountID = id
        case .new:
            let accName = newAccountName.trimmingCharacters(in: .whitespaces)
            let sameSite = model.accounts.filter { $0.name.hasPrefix(name) }.count
            accountID = model.addAccount(named: accName.isEmpty ? "\(name)·\(sameSite + 1)" : accName).id
        }
        model.addCard(title: name, url: parsed, accountID: accountID)
        dismiss()
    }
}

// MARK: - 账号管理

struct AccountEditor: View {
    enum Confirm: Identifiable { case signOut, delete; var id: Self { self } }

    let accountID: UUID
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var colorIndex: Int
    @State private var confirm: Confirm?
    @State private var error: String?

    init(account: Account) {
        accountID = account.id
        _name = State(initialValue: account.name)
        _colorIndex = State(initialValue: account.colorIndex % Palette.colors.count)
    }

    var body: some View {
        let items = model.cardsUsing(accountID)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle().fill(Palette.colors[colorIndex]).frame(width: 12, height: 12)
                Text("管理账号").font(.title3.weight(.semibold))
            }
            Form {
                TextField("名称", text: $name)
                LabeledContent("颜色") {
                    HStack(spacing: 10) {
                        ForEach(Palette.colors.indices, id: \.self) { i in
                            Circle().fill(Palette.colors[i]).frame(width: 18, height: 18)
                                .overlay(Circle().strokeBorder(Color.primary.opacity(i == colorIndex ? 0.9 : 0), lineWidth: 2).padding(-4))
                                .contentShape(Circle())
                                .onTapGesture { colorIndex = i }
                        }
                    }
                }
            }

            Text("使用这个账号的窗口（\(items.count)）").font(.headline)
            if items.isEmpty {
                Text("现在没有窗口在用这个账号。").font(.callout).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(items) { item in
                            HStack(spacing: 8) {
                                SiteIcon(url: item.card.url, size: 18)
                                Text(item.card.title).lineLimit(1)
                                Text(item.workspace.name).font(.caption).foregroundStyle(.secondary)
                                if item.card.isAsleep {
                                    Image(systemName: "moon.zzz.fill").font(.caption2).foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Button { dismiss(); model.jump(to: item.card.id) } label: {
                                    Image(systemName: "arrow.up.forward.app")
                                }
                                .buttonStyle(.borderless).help("打开这个窗口")
                                Button(role: .destructive) { model.deleteCard(item.card.id) } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless).help("删除这个窗口")
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 220)
            }
            Text("同一个账号的所有窗口共用一份登录数据（Cookie、网站存储）。")
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }

            HStack {
                Button("退出登录…") { confirm = .signOut }
                    .help("清空这个账号的登录数据，窗口保留")
                Button("删除账号…", role: .destructive) { confirm = .delete }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 500)
        .onChange(of: name) { error = nil }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible) {
            switch confirm {
            case .signOut:
                Button("退出登录", role: .destructive) { model.signOut(accountID); dismiss() }
            case .delete:
                Button("删除账号和 \(items.count) 个窗口", role: .destructive) { model.deleteAccount(accountID); dismiss() }
            case nil:
                EmptyView()
            }
        } message: {
            Text(confirm == .delete
                 ? "这个账号的登录数据会被永久删除，用它的窗口也会一起删除。"
                 : "这个账号的登录数据会被永久删除，窗口保留，之后需要重新登录。")
        }
    }

    private var confirmTitle: String {
        confirm == .delete ? "删除账号“\(name)”？" : "退出账号“\(name)”的登录？"
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { error = "请填写名称"; return }
        model.updateAccount(accountID, name: n, colorIndex: colorIndex)
        dismiss()
    }
}

// MARK: - 新建 / 编辑工作区

struct WorkspaceEditor: View {
    static let symbols = [
        "square.grid.2x2", "tv", "film", "play.rectangle", "music.note", "headphones",
        "book", "graduationcap", "briefcase", "building.2", "hammer", "chevron.left.forwardslash.chevron.right",
        "paintpalette", "pencil.and.outline", "gamecontroller", "cart", "bag", "creditcard",
        "newspaper", "envelope", "bubble.left.and.bubble.right", "person.2", "globe", "airplane",
        "house", "heart", "star", "leaf", "dumbbell", "fork.knife",
        "camera", "photo", "sparkles", "checkmark.seal", "flame", "moon.stars",
    ]

    let workspaceID: UUID?
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var symbol: String
    @State private var iconFile: String?
    @State private var importing = false
    @State private var error: String?

    init(workspace: Workspace?) {
        workspaceID = workspace?.id
        _name = State(initialValue: workspace?.name ?? "")
        _symbol = State(initialValue: workspace?.symbol ?? "square.grid.2x2")
        _iconFile = State(initialValue: workspace?.iconFile)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                preview.frame(width: 28, height: 28)
                Text(workspaceID == nil ? "新工作区" : "编辑工作区").font(.title3.weight(.semibold))
            }
            TextField("名称", text: $name, prompt: Text("例如：追剧"))
                .textFieldStyle(.roundedBorder)

            Text("图标").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 12), spacing: 6) {
                ForEach(Self.symbols, id: \.self) { s in
                    let chosen = iconFile == nil && symbol == s
                    Button { symbol = s; iconFile = nil } label: {
                        Image(systemName: s)
                            .font(.system(size: 16))
                            .frame(width: 34, height: 34)
                            .background(chosen ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.04),
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(chosen ? Color.accentColor : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .help(s)
                }
            }

            HStack(spacing: 10) {
                if let iconFile, let img = model.icons.workspaceImage(iconFile) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5))
                    Text("正在使用本地图片").font(.callout)
                    Button("移除") { self.iconFile = nil }.buttonStyle(.link)
                }
                Spacer()
                Button("从本地选择图片…") { importing = true }
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }

            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(workspaceID == nil ? "创建" : "保存") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onChange(of: name) { error = nil }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let file = model.icons.importWorkspaceIcon(from: url) {
                iconFile = file
                error = nil
            } else {
                error = "这张图片读不出来，换一张试试（支持 PNG、JPEG、HEIC 等）"
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let iconFile, let img = model.icons.workspaceImage(iconFile) {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: symbol).font(.system(size: 18))
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { error = "请填写名称"; return }
        if let id = workspaceID {
            model.updateWorkspace(id, name: n, symbol: symbol, iconFile: iconFile)
        } else {
            model.addWorkspace(name: n, symbol: symbol, iconFile: iconFile)
        }
        dismiss()
    }
}

// MARK: - 截图测试结果

struct SnapshotTestSheet: View {
    let result: SnapshotTestResult
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("截图测试").font(.title3.weight(.semibold))
            if let img = result.image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 520, maxHeight: 330)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if let e = result.error {
                Text("截图失败：\(e)").foregroundStyle(.red)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow { Text("媒体状态").foregroundStyle(.secondary); Text(result.media) }
                    GridRow { Text("黑色像素").foregroundStyle(.secondary); Text("\(Int(result.darkRatio * 100))%") }
                    GridRow { Text("判断").foregroundStyle(.secondary); Text(verdict).bold() }
                }
            }
            HStack { Spacer(); Button("好") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 560)
    }

    private var verdict: String {
        if result.darkRatio > 0.9 {
            return result.media == "正在播放" ? "黑屏：视频截不到（多半是 DRM 保护）" : "几乎全黑（页面本身可能就是深色）"
        }
        return "截图正常"
    }
}
