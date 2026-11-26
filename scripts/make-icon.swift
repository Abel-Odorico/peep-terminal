// Gera o ícone do app (monograma AD, dourado sobre azul profundo) em um iconset.
// Uso: swift scripts/make-icon.swift <pasta-iconset>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let rect = NSRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88)
    let path = NSBezierPath(roundedRect: rect, xRadius: s * 0.2, yRadius: s * 0.2)
    NSColor(srgbRed: 0x0B/255, green: 0x1F/255, blue: 0x3B/255, alpha: 1).setFill(); path.fill()
    NSColor(srgbRed: 0xC9/255, green: 0xA9/255, blue: 0x61/255, alpha: 0.4).setStroke(); path.lineWidth = s * 0.008; path.stroke()
    let font = NSFont(name: "Manrope-ExtraBold", size: s * 0.36) ?? NSFont.systemFont(ofSize: s * 0.36, weight: .heavy)
    let attrs: [NSAttributedString.Key: Any] = [.font: font,
        .foregroundColor: NSColor(srgbRed: 0xC9/255, green: 0xA9/255, blue: 0x61/255, alpha: 1), .kern: s * 0.01]
    let str = NSAttributedString(string: "AD", attributes: attrs)
    let size = str.size()
    str.draw(at: NSPoint(x: (s - size.width) / 2, y: (s - size.height) / 2 + s * 0.02))
    NSColor(srgbRed: 0xB8/255, green: 0x5C/255, blue: 0x4E/255, alpha: 1).setFill()
    NSBezierPath(rect: NSRect(x: s * 0.31, y: s * 0.27, width: s * 0.38, height: s * 0.018)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
