import Foundation
import WebKit

/// 删除一个账号的整份登录数据。
/// 只要还有网页占着，WebKit 就会拒绝删除，所以要保证内容先清空、目录最后一定删掉。
@MainActor
enum LoginData {
    /// 退出登录：清空内容，账号继续可用。网页还占着数据时也有效
    static func clear(_ id: UUID) async {
        await WKWebsiteDataStore(forIdentifier: id)
            .removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    /// 删除账号：连同目录一起删。这次删不掉（开过插件页面后，WebKit 会占用到退出为止）
    /// 就立即清空内容，目录留到下次启动再删
    static func erase(_ id: UUID) async {
        savePending(pending().union([id])) // 先记下，中途退出也不会漏
        try? await Task.sleep(for: .milliseconds(600)) // 等 WKWebView 释放
        if await !remove(id) {
            await clear(id)
            try? await Task.sleep(for: .seconds(2))
            guard await remove(id) else { return }
        }
        savePending(pending().subtracting([id]))
    }

    /// 启动时、打开任何网页之前调用：删掉上次没删成的
    static func finishPending(keeping accounts: Set<UUID>) async {
        let ids = pending().subtracting(accounts)
        savePending([]) // 先划掉再动手：万一出错，也不会每次启动都卡在这里
        guard !ids.isEmpty else { return }
        // WebKit 没初始化时直接删除会崩溃；创建任意一个存储就会初始化它
        _ = WKWebsiteDataStore.nonPersistent()
        var failed: Set<UUID> = []
        for id in ids where await !remove(id) { failed.insert(id) }
        savePending(failed)
    }

    private static func remove(_ id: UUID) async -> Bool {
        do {
            try await WKWebsiteDataStore.remove(forIdentifier: id)
            return true
        } catch {
            Debug.log("remove login data \(id) failed: \(error.localizedDescription)")
            return false
        }
    }

    private static func pending() -> Set<UUID> {
        guard let data = try? Data(contentsOf: Storage.pendingErasesURL) else { return [] }
        return (try? JSONDecoder().decode(Set<UUID>.self, from: data)) ?? []
    }

    private static func savePending(_ ids: Set<UUID>) {
        if ids.isEmpty { try? FileManager.default.removeItem(at: Storage.pendingErasesURL) }
        else if let data = try? JSONEncoder().encode(ids) { try? data.write(to: Storage.pendingErasesURL, options: .atomic) }
    }
}
