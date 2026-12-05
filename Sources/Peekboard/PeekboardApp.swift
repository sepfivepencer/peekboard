import SwiftUI

@main
struct PeekboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup("Peekboard") {
            RootView()
                .environmentObject(model)
                .environmentObject(model.pool)
                .environmentObject(model.icons)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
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
