// Renders each SVG with Quick Look on white and on black, then recovers a transparent PNG:
// alpha = 1 - (white - black), colour = black / alpha.
import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pb-icon-render")
try? FileManager.default.removeItem(at: tmp)
try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

func ql(_ svg: URL) -> CGImage {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
    p.arguments = ["-t", "-s", "1024", "-o", tmp.path, svg.path]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try! p.run(); p.waitUntilExit()
    let png = tmp.appendingPathComponent(svg.lastPathComponent + ".png")
    return NSImage(contentsOf: png)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
}

func pixels(_ img: CGImage) -> [UInt8] {
    var buf = [UInt8](repeating: 0, count: 1024 * 1024 * 4)
    let ctx = CGContext(data: &buf, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    return buf
}

let svgs = try! FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.pathExtension == "svg" }
for svg in svgs {
    let name = svg.deletingPathExtension().lastPathComponent
    let src = try! String(contentsOf: svg, encoding: .utf8)
    let w = tmp.appendingPathComponent("\(name)-w.svg"), b = tmp.appendingPathComponent("\(name)-b.svg")
    try! src.replacingOccurrences(of: "</defs>", with: "</defs><rect width=\"1024\" height=\"1024\" fill=\"#fff\"/>").write(to: w, atomically: true, encoding: .utf8)
    try! src.replacingOccurrences(of: "</defs>", with: "</defs><rect width=\"1024\" height=\"1024\" fill=\"#000\"/>").write(to: b, atomically: true, encoding: .utf8)
    let pw = pixels(ql(w)), pb = pixels(ql(b))
    var out = [UInt8](repeating: 0, count: pw.count)
    for i in stride(from: 0, to: pw.count, by: 4) {
        var diff = 0.0
        for c in 0..<3 { diff += Double(pw[i + c]) - Double(pb[i + c]) }
        let a = max(0, min(255, 255 - diff / 3))
        // premultiplied output: colour channels are the black render itself
        for c in 0..<3 { out[i + c] = UInt8(min(Double(pb[i + c]), a)) }
        out[i + 3] = UInt8(a.rounded())
    }
    let ctx = CGContext(data: &out, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("\(name)-1024.png"))
    print("rendered \(name)")
}
