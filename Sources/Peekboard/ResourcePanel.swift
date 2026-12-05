import SwiftUI

/// 右侧的实时资源面板：总量、每张运行中卡片的内存和 CPU（按内存排序，可直接休眠）、共享进程
struct ResourcePanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pool: WebViewPool
    @EnvironmentObject var monitor: ResourceMonitor
    @AppStorage("showResources") private var showResources = true

    private struct Item: Identifiable {
        let card: Card
        let workspace: Workspace
        let usage: ResourceMonitor.Usage?
        var id: UUID { card.id }
    }

    private var items: [Item] {
        model.workspaces.flatMap { ws in
            ws.cards.filter { pool.isLive($0.id) }.map { Item(card: $0, workspace: ws, usage: monitor.cards[$0.id]) }
        }
        .sorted { ($0.usage?.memoryMB ?? 0) > ($1.usage?.memoryMB ?? 0) }
    }

    private var asleepCount: Int { model.workspaces.flatMap(\.cards).filter(\.isAsleep).count }

    var body: some View {
        let items = items
        let maxMB = max(items.compactMap(\.usage?.memoryMB).max() ?? 1, 1)
        List {
            Section {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    stat(Self.formatMB(monitor.total.memoryMB), "总内存")
                    stat("\(Int(monitor.total.cpu.rounded()))%", "总 CPU")
                    stat("\(items.count)", "运行中")
                    stat("\(asleepCount)", "休眠")
                    Spacer(minLength: 0)
                    Button { showResources = false } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("关闭资源面板（⌥⌘R）")
                }
                .padding(.vertical, 4)
            }

            Section("网页（按内存排序）") {
                if items.isEmpty {
                    Text("没有运行中的网页").foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    row(item, maxMB: maxMB)
                }
                if !monitor.perPageAvailable && !items.isEmpty {
                    Text("系统没有提供部分网页的进程信息，这些网页只计入总量。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("共享进程") {
                ForEach(monitor.helpers) { h in
                    HStack {
                        Text(h.name)
                        Spacer()
                        usageText(h.usage)
                    }
                }
            }

            Section {
                Text("内存是各进程的物理占用，和活动监视器“内存”一列一致；CPU 是最近 \(Int(ResourceMonitor.interval)) 秒的平均，100% 等于占满一个核心。每 \(Int(ResourceMonitor.interval)) 秒刷新。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.semibold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ item: Item, maxMB: Double) -> some View {
        let isBackground = item.workspace.id != model.selectedWorkspaceID
        let mem = item.usage?.memoryMB ?? 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                SiteIcon(url: item.card.url, size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.card.title).lineLimit(1)
                    Text("\(item.workspace.name)\(isBackground ? "（后台）" : "") · \(model.account(item.card.accountID)?.name ?? "")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let u = item.usage { usageText(u) } else { Text("—").foregroundStyle(.tertiary) }
                Button { model.sleepCards([item.card.id]) } label: {
                    Image(systemName: "moon.zzz")
                }
                .buttonStyle(.borderless)
                .help("让它休眠，释放这些资源")
            }
            // 内存条：相对最大的那个；超过 500 MB 标橙色
            GeometryReader { g in
                Capsule().fill(Color.primary.opacity(0.08))
                    .overlay(alignment: .leading) {
                        Capsule().fill(mem > 500 ? Color.orange : Color.accentColor)
                            .frame(width: max(3, g.size.width * mem / maxMB))
                    }
            }
            .frame(height: 4)
            if monitor.sharedProcessCards.contains(item.card.id) {
                Text("和其他网页共用一个进程，数字是整个进程的").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 3)
    }

    private func usageText(_ u: ResourceMonitor.Usage) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(Self.formatMB(u.memoryMB)).font(.callout.monospacedDigit())
            Text(String(format: "CPU %.1f%%", u.cpu)).font(.caption.monospacedDigit())
                .foregroundStyle(u.cpu > 20 ? Color.orange : Color.secondary)
        }
    }

    static func formatMB(_ mb: Double) -> String {
        mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : "\(Int(mb.rounded())) MB"
    }
}
