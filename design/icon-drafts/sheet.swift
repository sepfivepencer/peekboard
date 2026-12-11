// Builds the comparison sheet: each concept at 1024 (shown at 50%), 128, 32 and 16 px on light and dark.
import AppKit

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
let names = [("A-zoom-grid", "A · Zoom Grid"), ("B-loupe-wall", "B · Loupe Wall"), ("C-pull-out-stack", "C · Pull-out Stack")]
let panelW = 860.0, rowH = 640.0, headH = 70.0
let W = panelW * 2, H = headH + rowH * Double(names.count)

func scaled(_ src: CGImage, _ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(src, in: CGRect(x: 0, y: 0, width: px, height: px))
    return ctx.makeImage()!
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let cg = NSGraphicsContext.current!.cgContext
cg.interpolationQuality = .none

func text(_ s: String, _ x: Double, _ yTop: Double, _ size: Double, _ color: NSColor, bold: Bool = false) {
    let attrs: [NSAttributedString.Key: Any] = [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size), .foregroundColor: color]
    let a = NSAttributedString(string: s, attributes: attrs)
    a.draw(at: NSPoint(x: x, y: H - yTop - a.size().height))
}

let light = NSColor(srgbRed: 0.93, green: 0.93, blue: 0.94, alpha: 1), dark = NSColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1)
for (i, bg) in [light, dark].enumerated() {
    bg.setFill(); NSRect(x: Double(i) * panelW, y: 0, width: panelW, height: H).fill()
    let fg = i == 0 ? NSColor(white: 0.15, alpha: 1) : NSColor(white: 0.9, alpha: 1)
    text(i == 0 ? "Light" : "Dark", Double(i) * panelW + 40, 22, 26, fg, bold: true)
}

for (r, (file, title)) in names.enumerated() {
    let src = NSImage(contentsOf: dir.appendingPathComponent("\(file)-1024.png"))!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    let top = headH + Double(r) * rowH
    for p in 0..<2 {
        let ox = Double(p) * panelW
        let fg = p == 0 ? NSColor(white: 0.25, alpha: 1) : NSColor(white: 0.8, alpha: 1)
        text(title, ox + 40, top + 6, 20, fg, bold: true)
        let big = scaled(src, 512)
        cg.draw(big, in: CGRect(x: ox + 30, y: H - (top + 40) - 512, width: 512, height: 512))
        text("1024 (50%)", ox + 236, top + 40 + 512 + 6, 14, fg)
        var y = top + 50
        for px in [128, 32, 16] {
            let img = scaled(src, px)
            let x = ox + 590 + (128 - Double(px)) / 2
            cg.draw(img, in: CGRect(x: x, y: H - y - Double(px), width: Double(px), height: Double(px)))
            text("\(px) px", ox + 730, y + Double(px) / 2 - 9, 14, fg)
            y += Double(px) + 46
        }
        // a Finder-like row: 16 px icon next to a file name, and a 64 px Dock-sized icon
        let d = scaled(src, 64)
        cg.draw(d, in: CGRect(x: ox + 622, y: H - y - 64, width: 64, height: 64))
        text("64 (Dock)", ox + 730, y + 22, 14, fg)
        y += 110
        let f = scaled(src, 16)
        cg.draw(f, in: CGRect(x: ox + 600, y: H - y - 16, width: 16, height: 16))
        text("Peekboard.app", ox + 622, y - 1, 13, fg)
    }
}
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent("comparison-sheet.png"))
print("sheet ok")
