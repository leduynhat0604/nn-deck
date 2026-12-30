// Vẽ biểu tượng ứng dụng. Chạy: swift Tools/make-icons.swift
import AppKit
func draw(_ px: Int, mac: Bool) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), inset = mac ? s * 0.1 : 0, r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    func c(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    let base = mac ? NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225) : NSBezierPath(rect: r)
    NSGradient(starting: c(0x23262D), ending: c(0x0B0C0F))!.draw(in: base, angle: -90)
    let colors = [0x34383F, 0x34383F, 0x34383F, 0x34383F, 0x4C8DFF, 0x34383F, 0x34383F, 0x34383F, 0x34383F]
    let pad = r.width * 0.19, gap = r.width * 0.045, k = (r.width - 2 * pad - 2 * gap) / 3
    for i in 0..<9 {
        let q = NSRect(x: r.minX + pad + CGFloat(i % 3) * (k + gap), y: r.minY + pad + CGFloat(i / 3) * (k + gap), width: k, height: k)
        let p = NSBezierPath(roundedRect: q, xRadius: k * 0.26, yRadius: k * 0.26)
        if i == 4 { NSGraphicsContext.saveGraphicsState(); let sh = NSShadow(); sh.shadowColor = c(0x4C8DFF, 0.8); sh.shadowBlurRadius = k * 0.45; sh.set(); c(0x4C8DFF).setFill(); p.fill(); NSGraphicsContext.restoreGraphicsState() }
        NSGradient(starting: c(colors[i]).blended(withFraction: 0.14, of: .white)!, ending: c(colors[i]))!.draw(in: p, angle: -90)
    }
    return rep.representation(using: .png, properties: [:])!
}
func write(_ dir: String, _ json: String, _ files: [(String, Int)], mac: Bool) {
    try! FileManager.default.createDirectory(atPath: dir + "/AppIcon.appiconset", withIntermediateDirectories: true)
    try! #"{"info":{"author":"xcode","version":1}}"#.write(toFile: dir + "/Contents.json", atomically: true, encoding: .utf8)
    try! json.write(toFile: dir + "/AppIcon.appiconset/Contents.json", atomically: true, encoding: .utf8)
    for (n, px) in files { try! draw(px, mac: mac).write(to: URL(fileURLWithPath: dir + "/AppIcon.appiconset/" + n)) }
}
let sizes = [16, 32, 128, 256, 512]
let images = sizes.flatMap { s in [1, 2].map { k in #"{"idiom":"mac","size":"\#(s)x\#(s)","scale":"\#(k)x","filename":"i\#(s * k).png"}"# } }
write("MacAgent/Assets.xcassets", #"{"images":[\#(images.joined(separator: ","))],"info":{"author":"xcode","version":1}}"#,
      Set(sizes.flatMap { [$0, $0 * 2] }).map { ("i\($0).png", $0) }, mac: true)
write("iPhone/Assets.xcassets", #"{"images":[{"idiom":"universal","platform":"ios","size":"1024x1024","filename":"icon.png"}],"info":{"author":"xcode","version":1}}"#, [("icon.png", 1024)], mac: false)
