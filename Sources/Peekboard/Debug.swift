import SwiftUI

/// 调试：设置环境变量 PEEKBOARD_DEBUG=1 时，把布局尺寸写进 debug.log
enum Debug {
    static let enabled = ProcessInfo.processInfo.environment["PEEKBOARD_DEBUG"] != nil
    static let url = Storage.root.appendingPathComponent("debug.log")
    static func log(_ s: String) {
        guard enabled else { return }
        let line = "\(String(format: "%.3f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

extension View {
    func debugSize(_ name: String) -> some View {
        background(GeometryReader { g in
            Color.clear
                .onAppear { Debug.log("\(name) appear \(g.frame(in: .global))") }
                .onChange(of: g.frame(in: .global)) { _, f in Debug.log("\(name) \(f)") }
        })
    }
}
