import AppKit
import SwiftUI

/// 一个已安装的插件（标准浏览器扩展）。文件放在 Extensions/<id>/
struct InstalledExtension: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var version: String
    var summary: String
    var enabled = true
    /// 在哪些账号生效；nil = 所有账号（包括以后新建的）
    var accountIDs: [UUID]?
    /// 用户同意过的权限和网站范围
    var grantedPermissions: [String]
    var grantedPatterns: [String]

    var folder: URL { Storage.extensionsDir.appendingPathComponent(id.uuidString, isDirectory: true) }
    func applies(to account: UUID) -> Bool { enabled && (accountIDs?.contains(account) ?? true) }
}

/// 解包好、等用户确认权限的插件
struct PendingExtension: Identifiable {
    let id = UUID()
    let folder: URL
    let name: String
    let version: String
    let summary: String
    let icon: NSImage?
    let permissions: [String]
    let patterns: [String]
    let allSites: Bool
    /// 插件要用、但 WebKit 不支持的功能
    let unsupported: [String]
    let warnings: [String]
    /// 同名插件已安装：这次是更新
    let replacing: InstalledExtension?
}

/// 放大网页时，工具栏上的一个插件按钮
struct ExtensionButton: Identifiable {
    let id: UUID
    let label: String
    let icon: NSImage?
    let badge: String
    let enabled: Bool
}

struct ExtensionImportError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// 插件列表、导入和保存。真正运行插件的是 ExtensionEngine（macOS 15.4+）。
@MainActor
final class ExtensionStore: ObservableObject {
    @Published private(set) var list: [InstalledExtension] = []
    @Published var pending: PendingExtension?
    @Published var importing = false
    @Published var importError: String?
    @Published var showManager = false
    /// 每个插件的运行错误
    @Published var errors: [UUID: [String]] = [:]
    /// 插件有变化、但网页还没刷新的账号
    @Published private(set) var needsReload: Set<UUID> = []
    /// 图标、角标变化时 +1，让工具栏重画
    @Published var revision = 0

    weak var model: AppModel?
    private var engineBox: AnyObject?

    @available(macOS 15.4, *)
    var engine: ExtensionEngine? { engineBox as? ExtensionEngine }

    static var isSupported: Bool {
        if #available(macOS 15.4, *) { return true }
        return false
    }

    /// 启动时调用一次：读列表、加载插件。返回之后再打开网页，插件才能从第一次加载起就生效。
    func start(model: AppModel) async {
        self.model = model
        guard #available(macOS 15.4, *) else { return }
        if let data = try? Data(contentsOf: Storage.extensionsURL),
           let saved = try? JSONDecoder().decode([InstalledExtension].self, from: data) { list = saved }
        removeLeftoverFolders()
        let engine = ExtensionEngine(store: self, model: model)
        engineBox = engine
        for ext in list where ext.enabled { await engine.loadFiles(ext) }
        engine.syncAll()
    }

    // MARK: 导入

    /// 从文件夹或 .zip 导入：先复制 / 解包到临时目录，检查后交给用户确认权限
    func importPackage(_ source: URL) async {
        guard #available(macOS 15.4, *), let engine, !importing else { return }
        importing = true
        importError = nil
        defer { importing = false }
        let staging = Storage.extensionsDir.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        do {
            let root = try await Task.detached { try ExtensionPackage.unpack(source, to: staging) }.value
            pending = try await engine.inspect(root, installed: list)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            importError = error.localizedDescription
        }
    }

    func cancelPending() {
        if let p = pending { removeStaging(of: p) }
        pending = nil
    }

    /// 用户看过权限、点了安装
    func confirmPending(accountIDs: [UUID]?) async {
        guard #available(macOS 15.4, *), let engine, let p = pending else { return }
        var ext = p.replacing ?? InstalledExtension(name: p.name, version: p.version, summary: p.summary,
                                                    grantedPermissions: [], grantedPatterns: [])
        let affectedBefore = accounts(for: ext)
        ext.name = p.name
        ext.version = p.version
        ext.summary = p.summary
        ext.enabled = true
        ext.accountIDs = accountIDs
        ext.grantedPermissions = p.permissions
        ext.grantedPatterns = p.patterns

        engine.unloadEverywhere(ext.id)
        do {
            if FileManager.default.fileExists(atPath: ext.folder.path) { try FileManager.default.removeItem(at: ext.folder) }
            try FileManager.default.moveItem(at: p.folder, to: ext.folder)
        } catch {
            importError = "保存插件失败：\(error.localizedDescription)"
            cancelPending()
            return
        }
        removeStaging(of: p)
        pending = nil
        errors[ext.id] = nil
        if let i = list.firstIndex(where: { $0.id == ext.id }) { list[i] = ext } else { list.append(ext) }
        save()
        await engine.loadFiles(ext)
        engine.syncAll()
        markReload(affectedBefore.union(accounts(for: ext)))
    }

    private func removeStaging(of p: PendingExtension) {
        // manifest 可能在压缩包的子文件夹里，要删的是整个 staging-… 目录
        var dir = p.folder
        while dir.path.count > Storage.extensionsDir.path.count, !dir.lastPathComponent.hasPrefix("staging-") {
            dir.deleteLastPathComponent()
        }
        if dir.lastPathComponent.hasPrefix("staging-") { try? FileManager.default.removeItem(at: dir) }
    }

    private func removeLeftoverFolders() {
        let keep = Set(list.map(\.id.uuidString))
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Storage.extensionsDir, includingPropertiesForKeys: nil)) ?? []
        for d in dirs where !keep.contains(d.lastPathComponent) { try? FileManager.default.removeItem(at: d) }
    }

    // MARK: 管理

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        change(id) { $0.enabled = enabled }
    }

    func setAccounts(_ id: UUID, _ accountIDs: [UUID]?) {
        change(id) { $0.accountIDs = accountIDs }
    }

    private func change(_ id: UUID, _ edit: (inout InstalledExtension) -> Void) {
        guard #available(macOS 15.4, *), let engine, let i = list.firstIndex(where: { $0.id == id }) else { return }
        let before = accounts(for: list[i])
        edit(&list[i])
        let ext = list[i]
        save()
        Task {
            if ext.enabled { await engine.loadFiles(ext) }
            engine.syncAll()
            markReload(before.symmetricDifference(accounts(for: ext)))
        }
    }

    func remove(_ id: UUID) {
        guard #available(macOS 15.4, *), let engine, let ext = list.first(where: { $0.id == id }) else { return }
        let affected = accounts(for: ext)
        engine.unloadEverywhere(id)
        list.removeAll { $0.id == id }
        errors[id] = nil
        save()
        try? FileManager.default.removeItem(at: ext.folder)
        markReload(affected)
        let accountIDs = model?.accounts.map(\.id) ?? []
        Task { for a in accountIDs { await engine.purgeData(account: a, extensionID: id) } }
    }

    /// 插件运行中又申请了权限，用户同意后记下来
    func addGrants(_ id: UUID, permissions: [String] = [], patterns: [String] = []) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].grantedPermissions = Array(Set(list[i].grantedPermissions).union(permissions)).sorted()
        list[i].grantedPatterns = Array(Set(list[i].grantedPatterns).union(patterns)).sorted()
        save()
    }

    func openOptions(_ id: UUID) {
        guard #available(macOS 15.4, *) else { return }
        engine?.openOptions(id)
    }

    func hasOptions(_ id: UUID) -> Bool {
        guard #available(macOS 15.4, *) else { return false }
        return engine?.hasOptions(id) ?? false
    }

    func icon(_ id: UUID) -> NSImage? {
        guard #available(macOS 15.4, *) else { return nil }
        return engine?.icon(id)
    }

    // MARK: 工具栏

    func buttons(for card: Card) -> [ExtensionButton] {
        guard #available(macOS 15.4, *) else { return [] }
        return engine?.buttons(for: card) ?? []
    }

    func press(_ id: UUID, card: Card) {
        guard #available(macOS 15.4, *) else { return }
        engine?.press(id, card: card)
    }

    // MARK: 刷新

    private func accounts(for ext: InstalledExtension) -> Set<UUID> {
        Set((model?.accounts ?? []).map(\.id).filter { ext.applies(to: $0) })
    }

    /// 只标记有网页在运行的账号；不自动刷新，免得丢掉用户正在填的内容
    private func markReload(_ accounts: Set<UUID>) {
        guard let model else { return }
        let running = Set(model.workspaces.flatMap(\.cards).filter { model.pool.isLive($0.id) }.map(\.accountID))
        needsReload.formUnion(accounts.intersection(running))
    }

    func reloadAffected() {
        guard let model else { return }
        for card in model.workspaces.flatMap(\.cards) where needsReload.contains(card.accountID) { model.pool.reload(card.id) }
        needsReload = []
    }

    // MARK: 账号

    /// 退出登录 / 删除账号前调用：放开这个账号的登录存储，否则 WebKit 删不掉它
    func releaseAccount(_ accountID: UUID) {
        needsReload.remove(accountID)
        guard #available(macOS 15.4, *) else { return }
        engine?.release(account: accountID)
    }

    func accountDeleted(_ accountID: UUID) {
        for i in list.indices where list[i].accountIDs?.contains(accountID) == true {
            list[i].accountIDs?.removeAll { $0 == accountID }
        }
        save()
        guard #available(macOS 15.4, *), let engine else { return }
        Task { await engine.purgeData(account: accountID, extensionID: nil) }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(list) { try? data.write(to: Storage.extensionsURL, options: .atomic) }
    }
}

/// 解包和安全检查（不碰 WebKit，在后台线程跑）
enum ExtensionPackage {
    static let maxBytes = 300 * 1_048_576

    /// 返回 manifest.json 所在的文件夹
    static func unpack(_ source: URL, to staging: URL) throws -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir) else { throw ExtensionImportError("找不到这个文件") }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let content = staging.appendingPathComponent("content", isDirectory: true)

        if isDir.boolValue {
            // 先确认是插件，免得误选一个很大的文件夹被整个复制
            guard findManifest(in: source) != nil else { throw ExtensionImportError("这个文件夹里没有 manifest.json，不是浏览器插件") }
            guard try folderSize(source) <= maxBytes else { throw ExtensionImportError("插件太大（超过 300 MB）") }
            try fm.copyItem(at: source, to: content)
        } else {
            guard try zipContentSize(source) <= maxBytes else { throw ExtensionImportError("插件太大（解压后超过 300 MB）") }
            try fm.createDirectory(at: content, withIntermediateDirectories: true)
            guard try run("/usr/bin/unzip", ["-q", "-o", source.path, "-d", content.path]).status <= 1 else {
                throw ExtensionImportError("这个压缩包打不开，可能已损坏或不是 .zip")
            }
        }
        try rejectOutsideLinks(in: content)
        guard let root = findManifest(in: content) else { throw ExtensionImportError("里面没有 manifest.json，不是浏览器插件") }
        return root
    }

    /// manifest.json 可能在根目录，也可能在压缩包里的一两层文件夹下
    private static func findManifest(in root: URL, depth: Int = 0) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: root.appendingPathComponent("manifest.json").path) { return root }
        guard depth < 2 else { return nil }
        let children = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                    options: .skipsHiddenFiles)) ?? []
        for c in children.sorted(by: { $0.path < $1.path }) where c.lastPathComponent != "__MACOSX" {
            let v = try? c.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard v?.isDirectory == true, v?.isSymbolicLink != true else { continue }
            if let found = findManifest(in: c, depth: depth + 1) { return found }
        }
        return nil
    }

    /// 符号链接如果指向插件外面，插件就能读到用户的其他文件，直接拒绝
    static func rejectOutsideLinks(in root: URL) throws {
        let base = root.resolvingSymlinksInPath().path + "/"
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return }
        for case let url as URL in e where (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
            guard (url.resolvingSymlinksInPath().path + "/").hasPrefix(base) else {
                throw ExtensionImportError("插件里有指向外部文件的链接（\(url.lastPathComponent)），为安全起见没有导入")
            }
        }
    }

    private static func folderSize(_ root: URL) throws -> Int {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total = 0
        for case let url as URL in e {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if total > maxBytes { break }
        }
        return total
    }

    /// zipinfo -t 的最后一行："12 files, 34567 bytes uncompressed, …"
    private static func zipContentSize(_ zip: URL) throws -> Int {
        let r = try run("/usr/bin/zipinfo", ["-t", zip.path])
        guard r.status == 0, let m = r.output.range(of: #"(\d+) bytes uncompressed"#, options: .regularExpression),
              let n = Int(r.output[m].split(separator: " ")[0]) else {
            throw ExtensionImportError("这个压缩包打不开，可能已损坏或不是 .zip")
        }
        return n
    }

    private static func run(_ tool: String, _ args: [String]) throws -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice // 加密的压缩包会问密码，不要卡住
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// 权限的中文说明
enum ExtensionPermissionText {
    private static let known: [String: String] = [
        "activeTab": "点击插件时，读取当前网页",
        "alarms": "定时执行任务",
        "clipboardWrite": "写入剪贴板",
        "contextMenus": "添加右键菜单（Peekboard 暂不显示）",
        "menus": "添加右键菜单（Peekboard 暂不显示）",
        "cookies": "读取和修改 Cookie（包括登录状态）",
        "declarativeNetRequest": "拦截网络请求（例如广告）",
        "declarativeNetRequestFeedback": "查看被拦截的请求",
        "declarativeNetRequestWithHostAccess": "在允许的网站上拦截或修改网络请求",
        "nativeMessaging": "和 Mac 上的其他 App 通信（Peekboard 不支持）",
        "scripting": "在网页里运行脚本",
        "storage": "保存插件自己的数据",
        "tabs": "查看打开的网页的标题和网址",
        "unlimitedStorage": "保存大量数据",
        "webNavigation": "知道你打开了哪些网页",
        "webRequest": "观察网络请求",
    ]
    /// WebKit 认识的权限；manifest 里出现的其他权限就是不支持的
    static func isKnown(_ p: String) -> Bool { known[p] != nil }
    static func label(_ p: String) -> String { known[p] ?? p }
}
