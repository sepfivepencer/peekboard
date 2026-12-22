import Darwin
import Foundation
import WebKit

/// 实时资源监控：主程序 + 它启动的所有 WebKit 进程（每张卡片的网页进程、图形、网络）。
/// 内存 = 物理占用（与活动监视器"内存"一列一致）；CPU = 最近一次采样间隔的平均，100% = 一个核心。
@MainActor
final class ResourceMonitor: ObservableObject {
    struct Usage: Equatable {
        var memoryMB: Double
        var cpu: Double
    }

    struct Helper: Identifiable {
        let id: pid_t
        let name: String
        let usage: Usage
    }

    /// 每张运行中的卡片 → 它的网页进程用量
    @Published private(set) var cards: [UUID: Usage] = [:]
    /// 几张卡片共用同一个网页进程时，记下来（数字是整个进程的）
    @Published private(set) var sharedProcessCards: Set<UUID> = []
    /// 主程序、图形、网络等共享进程
    @Published private(set) var helpers: [Helper] = []
    @Published private(set) var total = Usage(memoryMB: 0, cpu: 0)
    /// 系统不让读每个网页进程时为 false（只剩主程序的数字）
    @Published private(set) var perPageAvailable = true

    weak var pool: WebViewPool?
    private var last: [pid_t: (cpu: UInt64, at: UInt64)] = [:]
    private var timer: Timer?
    static let interval: TimeInterval = 3

    /// 只有资源面板或底部仪表盘打开时才采样；都关了就停掉，不占资源
    func setActive(_ active: Bool) {
        if active {
            guard timer == nil else { return }
            sample()
            timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
        } else {
            timer?.invalidate()
            timer = nil
            last = [:]
        }
    }

    func sample() {
        let me = getpid()
        var pids: Set<pid_t> = [me]

        // 1. 卡片 → 网页进程（WebKit 非公开属性；拿不到时退回只统计整体）
        var cardPID: [UUID: pid_t] = [:]
        for (id, wv) in pool?.allViews ?? [:] {
            if let pid = Self.webProcessID(of: wv) { cardPID[id] = pid; pids.insert(pid) }
        }
        perPageAvailable = cardPID.count == (pool?.allViews.count ?? 0)

        // 2. 由本 App 负责的其他 WebKit 进程（图形、网络、预热的网页进程）
        if let responsible = Self.responsiblePID {
            for pid in Self.allPIDs() where pid != me && !pids.contains(pid) {
                if Self.executableName(pid).hasPrefix("com.apple.WebKit."), responsible(pid) == me {
                    pids.insert(pid)
                }
            }
        }

        // 3. 逐个进程取物理内存和 CPU 时间
        let now = mach_absolute_time()
        var usage: [pid_t: Usage] = [:]
        for pid in pids {
            guard let u = Self.rusage(pid) else { continue }
            var cpu = 0.0
            if let prev = last[pid], now > prev.at, u.cpuTime >= prev.cpu {
                // rusage 的 CPU 时间和 mach_absolute_time 用同一种计时单位，直接相除
                cpu = Double(u.cpuTime - prev.cpu) / Double(now - prev.at) * 100
            }
            last[pid] = (u.cpuTime, now)
            usage[pid] = Usage(memoryMB: Double(u.footprint) / 1_048_576, cpu: cpu)
        }
        last = last.filter { pids.contains($0.key) }

        // 4. 汇总
        var cardUsage: [UUID: Usage] = [:]
        var pidCount: [pid_t: Int] = [:]
        for (_, pid) in cardPID { pidCount[pid, default: 0] += 1 }
        for (id, pid) in cardPID { if let u = usage[pid] { cardUsage[id] = u } }
        cards = cardUsage
        sharedProcessCards = Set(cardPID.filter { (pidCount[$0.value] ?? 0) > 1 }.map(\.key))

        let cardPIDs = Set(cardPID.values)
        helpers = usage.filter { !cardPIDs.contains($0.key) }
            .map { Helper(id: $0.key, name: Self.displayName($0.key, me: me), usage: $0.value) }
            .sorted { $0.usage.memoryMB > $1.usage.memoryMB }
        total = Usage(memoryMB: usage.values.map(\.memoryMB).reduce(0, +),
                      cpu: usage.values.map(\.cpu).reduce(0, +))
        if Debug.enabled {
            let parts = usage.sorted { $0.key < $1.key }.map { "\($0.key):\(Int($0.value.memoryMB))MB/\(String(format: "%.1f", $0.value.cpu))%" }
            Debug.log("monitor total=\(Int(total.memoryMB))MB cpu=\(String(format: "%.1f", total.cpu))% cards=\(cardPID.count) \(parts.joined(separator: " "))")
        }
    }

    // MARK: 系统调用

    private static func rusage(_ pid: pid_t) -> (footprint: UInt64, cpuTime: UInt64)? {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard r == 0 else { return nil }
        return (info.ri_phys_footprint, info.ri_user_time + info.ri_system_time)
    }

    private static func allPIDs() -> [pid_t] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var buf = [pid_t](repeating: 0, count: Int(n) + 64)
        let count = proc_listallpids(&buf, Int32(buf.count * MemoryLayout<pid_t>.size))
        return Array(buf.prefix(Int(max(0, count))))
    }

    private static func executableName(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return "" }
        return (String(cString: buf) as NSString).lastPathComponent
    }

    private static func displayName(_ pid: pid_t, me: pid_t) -> String {
        if pid == me { return "Peekboard 主程序" }
        let name = executableName(pid)
        if name.hasSuffix(".GPU") { return "图形（GPU）" }
        if name.hasSuffix(".Networking") { return "网络" }
        if name.hasSuffix(".WebContent") { return "其他网页进程（插件、备用）" }
        return name
    }

    /// 网页进程 ID：WebKit 的非公开属性 _webProcessIdentifier（不上架 App Store，可以用）
    private static func webProcessID(of wv: WKWebView) -> pid_t? {
        guard wv.responds(to: NSSelectorFromString("_webProcessIdentifier")),
              let n = wv.value(forKey: "_webProcessIdentifier") as? NSNumber else { return nil }
        let pid = n.int32Value
        return pid > 0 ? pid : nil
    }

    /// 系统私有函数：一个进程"由谁负责"（WebKit 的辅助进程由启动它的 App 负责）
    private typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
    private static let responsiblePID: ResponsibleFn? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let sym = dlsym(rtldDefault, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: ResponsibleFn.self)
    }()
}
