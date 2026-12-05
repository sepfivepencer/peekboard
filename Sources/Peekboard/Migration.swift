import Foundation

/// 从旧名字（Spaces Wall 原型）迁移数据：工作区数据和每个账号的登录数据。
/// 必须在创建任何 WKWebView / WKWebsiteDataStore 之前运行。
enum Migration {
    static func run() {
        let fm = FileManager.default
        let library = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]

        // 1. 每个账号的登录数据：~/Library/WebKit/<旧 bundle id>/WebsiteDataStore/<账号ID>
        let oldStores = library.appendingPathComponent("WebKit/io.github.spaceswall/WebsiteDataStore")
        let newStores = library.appendingPathComponent("WebKit/io.github.peekboard/WebsiteDataStore")
        if let ids = try? fm.contentsOfDirectory(atPath: oldStores.path), !ids.isEmpty {
            try? fm.createDirectory(at: newStores, withIntermediateDirectories: true)
            for id in ids where !fm.fileExists(atPath: newStores.appendingPathComponent(id).path) {
                try? fm.moveItem(at: oldStores.appendingPathComponent(id), to: newStores.appendingPathComponent(id))
            }
            if (try? fm.contentsOfDirectory(atPath: oldStores.path))?.isEmpty ?? true {
                try? fm.removeItem(at: library.appendingPathComponent("WebKit/io.github.spaceswall"))
            }
        }
    }

    /// 2. 工作区、账号、截图、图标：~/Library/Application Support/<旧名字>
    static func migrateAppSupport(to dir: URL) {
        let fm = FileManager.default
        let old = dir.deletingLastPathComponent().appendingPathComponent("SpacesWall", isDirectory: true)
        if !fm.fileExists(atPath: dir.path), fm.fileExists(atPath: old.path) {
            try? fm.moveItem(at: old, to: dir)
        }
    }
}
