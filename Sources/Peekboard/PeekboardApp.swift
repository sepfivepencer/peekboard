import SwiftUI

@main
struct PeekboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @AppStorage("showResources") private var showResources = false
    @AppStorage("showHUD") private var showHUD = true

    var body: some Scene {
        WindowGroup("Peekboard") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.pool)
                .environmentObject(model.icons)
                .environmentObject(model.monitor)
                .environmentObject(model.extensions)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            // 放进系统自带的"显示"菜单，不另建同名菜单
            CommandGroup(after: .toolbar) {
                Divider()
                Toggle("资源占用面板", isOn: $showResources)
                    .keyboardShortcut("r", modifiers: [.command, .option])
                Toggle("底部仪表盘", isOn: $showHUD)
                    .keyboardShortcut("d", modifiers: [.command, .option])
                Button("插件…") { model.extensions.showManager = true }
                    .keyboardShortcut("e", modifiers: [.command, .option])
            }
            CommandMenu("工作区") {
                ForEach(Array(model.workspaces.prefix(9).enumerated()), id: \.element.id) { index, ws in
                    Button(ws.name) { model.selectedWorkspaceID = ws.id }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .control)
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
