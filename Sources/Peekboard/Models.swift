import SwiftUI

/// 一个账号 = 一份独立的登录存储（Cookie、localStorage、IndexedDB……）。
/// `id` 同时就是 `WKWebsiteDataStore(forIdentifier:)` 用的标识。
struct Account: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var colorIndex: Int

    var color: Color { Palette.colors[colorIndex % Palette.colors.count] }
}

/// 一张卡片 = 网址 + 账号。同一个网址配不同账号，就是同站多账号。
struct Card: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var title: String
    var url: URL
    var accountID: UUID
    /// 用户手动让它休眠：不加载网页、只显示网站图标，直到被唤醒
    var asleep: Bool? = nil

    var isAsleep: Bool { asleep ?? false }
}

struct Workspace: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var symbol: String
    var cards: [Card]
    /// 用户上传的本地图标（存在 App 目录里的文件名）；为空时用 symbol
    var iconFile: String? = nil
    /// 离开这个工作区后，网页还保持运行多少分钟才休眠。nil = 默认 5 分钟；-1 = 永不休眠
    var keepAliveMinutes: Int? = nil

    static let defaultKeepAlive = 5
    var keepAlive: Int { keepAliveMinutes ?? Self.defaultKeepAlive }
}

enum KeepAlive {
    static let options: [(minutes: Int, label: String)] = [
        (1, "1 分钟"), (5, "5 分钟（默认）"), (15, "15 分钟"), (30, "30 分钟"), (60, "1 小时"), (-1, "永不休眠"),
    ]
}

/// 卡片墙上的一组：同一网站的卡片（≥2 张）排在一起；只有一张的归进"其他"
struct CardGroup: Identifiable {
    let id: String
    /// 同站分组的代表网址（取图标用）；"其他"组为 nil
    let siteURL: URL?
    let cards: [Card]

    var isOther: Bool { siteURL == nil }

    static func make(_ cards: [Card]) -> [CardGroup] {
        var order: [String] = []
        var buckets: [String: [Card]] = [:]
        for c in cards {
            let key = c.url.siteKey
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(c)
        }
        var groups: [CardGroup] = []
        var others: [Card] = []
        for key in order {
            let cs = buckets[key] ?? []
            if cs.count >= 2 { groups.append(CardGroup(id: key, siteURL: cs[0].url, cards: cs)) }
            else { others += cs }
        }
        if !others.isEmpty { groups.append(CardGroup(id: "其他", siteURL: nil, cards: others)) }
        return groups
    }
}

struct LibraryFile: Codable {
    var accounts: [Account]
    var workspaces: [Workspace]
}

enum Palette {
    static let colors: [Color] = [.purple, .teal, .orange, .pink, .blue, .green, .indigo, .brown]
}

enum CardStatus: Equatable {
    case live       // WKWebView 在内存里
    case playing    // 正在播放媒体
    case sleeping   // 已释放，只剩截图
}

enum Storage {
    static let root: URL = {
        // 测试时可用 PEEKBOARD_DATA_DIR 指定另一个目录，不碰正式数据
        let dir: URL
        if let custom = ProcessInfo.processInfo.environment["PEEKBOARD_DATA_DIR"], !custom.isEmpty {
            dir = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            dir = base.appendingPathComponent("Peekboard", isDirectory: true)
            Migration.migrateAppSupport(to: dir)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static let libraryURL = root.appendingPathComponent("library.json")
    static let snapshotsDir: URL = {
        let dir = root.appendingPathComponent("Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static let pendingErasesURL = root.appendingPathComponent("pending-erases.json")
    static let extensionsURL = root.appendingPathComponent("extensions.json")
    static let extensionsDir: URL = {
        let dir = root.appendingPathComponent("Extensions", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static let iconsDir: URL = {
        let dir = root.appendingPathComponent("Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static func snapshotURL(_ id: UUID) -> URL { snapshotsDir.appendingPathComponent("\(id.uuidString).jpg") }
}

extension LibraryFile {
    /// 第一次启动时的默认数据：包含第一周要验证的所有场景。
    static func makeDefault() -> LibraryFile {
        let netflix = Account(name: "Netflix", colorIndex: 0)
        let disney = Account(name: "Disney+", colorIndex: 1)
        let hbo = Account(name: "HBO Max", colorIndex: 2)
        let googlePersonal = Account(name: "Google·个人", colorIndex: 3)
        let googleSchool = Account(name: "Google·学校", colorIndex: 4)
        let general = Account(name: "默认", colorIndex: 5)

        func card(_ t: String, _ u: String, _ a: Account) -> Card {
            Card(title: t, url: URL(string: u)!, accountID: a.id)
        }

        let validate = Workspace(name: "验证", symbol: "checkmark.seal", cards: [
            card("Netflix", "https://www.netflix.com/browse", netflix),
            card("Disney+", "https://www.disneyplus.com", disney),
            card("HBO Max", "https://play.hbomax.com", hbo),
            card("Gmail", "https://mail.google.com", googlePersonal),
            card("Gmail", "https://mail.google.com", googleSchool),
            card("YouTube", "https://www.youtube.com", general),
        ])
        let watch = Workspace(name: "追剧", symbol: "tv", cards: [
            card("Netflix", "https://www.netflix.com/browse", netflix),
            card("Disney+", "https://www.disneyplus.com", disney),
            card("HBO Max", "https://play.hbomax.com", hbo),
            card("YouTube", "https://www.youtube.com", general),
            card("哔哩哔哩", "https://www.bilibili.com", general),
        ])
        let study = Workspace(name: "学习", symbol: "book", cards: [
            card("Google 文档", "https://docs.google.com", googleSchool),
            card("GitHub", "https://github.com", general),
            card("维基百科", "https://zh.wikipedia.org", general),
        ])
        return LibraryFile(accounts: [netflix, disney, hbo, googlePersonal, googleSchool, general],
                           workspaces: [validate, watch, study])
    }
}
