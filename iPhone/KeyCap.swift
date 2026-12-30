import NNDeckKit
import SwiftUI
import UIKit

/// Ảnh logo đã cắt hết lề trong suốt, kèm màu mép để lấp kín bốn góc phím.
struct Artwork {
    let image: UIImage
    /// Logo phủ kín khung (biểu tượng ứng dụng) hay chỉ là hình rời trên nền trong.
    let full: Bool
    let edge: Color

    @MainActor private static let cache = NSCache<NSString, Box>()
    private final class Box { let a: Artwork; init(_ a: Artwork) { self.a = a } }

    @MainActor static func make(_ key: String, _ image: UIImage) -> Artwork {
        if let b = cache.object(forKey: key as NSString) { return b.a }
        let a = trim(image)
        cache.setObject(Box(a), forKey: key as NSString)
        return a
    }

    private static func trim(_ src: UIImage) -> Artwork {
        let n = 128
        guard let cg = src.cgImage, src.hasTransparency else { return Artwork(image: src, full: true, edge: .black) }
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok = px.withUnsafeMutableBytes { p in
            guard let c = CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        guard ok else { return Artwork(image: src, full: false, edge: .black) }
        func solid(_ x: Int, _ y: Int) -> Bool { px[(y * n + x) * 4 + 3] > 200 }
        var x0 = n, x1 = -1, y0 = n, y1 = -1, count = 0
        for y in 0..<n { for x in 0..<n where solid(x, y) { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y); count += 1 } }
        guard x1 > x0, y1 > y0 else { return Artwork(image: src, full: false, edge: .black) }
        let w = x1 - x0 + 1, h = y1 - y0 + 1, full = Double(count) > 0.86 * Double(w * h) && abs(w - h) < 12
        // Vào trong mép một chút để bỏ viền sáng mờ của biểu tượng macOS.
        let inset = full ? 2 : 0, k = CGFloat(cg.width) / CGFloat(n), ky = CGFloat(cg.height) / CGFloat(n)
        let r = CGRect(x: CGFloat(x0 + inset) * k, y: CGFloat(y0 + inset) * ky, width: CGFloat(w - inset * 2) * k, height: CGFloat(h - inset * 2) * ky)
        var sum = (0, 0, 0)
        for (x, y) in [(x0 + 5, (y0 + y1) / 2), (x1 - 5, (y0 + y1) / 2), ((x0 + x1) / 2, y0 + 5), ((x0 + x1) / 2, y1 - 5)] {
            let i = (min(max(y, 0), n - 1) * n + min(max(x, 0), n - 1)) * 4
            sum.0 += Int(px[i]); sum.1 += Int(px[i + 1]); sum.2 += Int(px[i + 2])
        }
        return Artwork(image: cg.cropping(to: r).map { UIImage(cgImage: $0) } ?? src, full: full,
                       edge: Color(red: Double(sum.0) / 1020, green: Double(sum.1) / 1020, blue: Double(sum.2) / 1020))
    }
}

/// Phím logo lớn: màn hình phủ kín, viền nhựa đen và mặt kính.
struct KeyCap<Screen: View>: View {
    let frame: CGSize
    @ViewBuilder let screen: Screen

    static func radius(_ f: CGSize) -> CGFloat { min(f.width, f.height) * 0.22 }
    var body: some View {
        let s = min(frame.width, frame.height), rim = max(2.5, s * 0.032), r = Self.radius(frame)
        let outer = RoundedRectangle(cornerRadius: r, style: .continuous), inner = RoundedRectangle(cornerRadius: r - rim, style: .continuous)
        ZStack {
            outer.fill(Color(white: 0.03))
            screen.frame(width: frame.width - rim * 2, height: frame.height - rim * 2).clipShape(inner)
                .overlay { inner.strokeBorder(.black.opacity(0.55), lineWidth: max(1, s * 0.012)) }
                .overlay { // ánh phản chiếu trên mặt kính
                    LinearGradient(stops: [.init(color: .white.opacity(0.22), location: 0), .init(color: .white.opacity(0.04), location: 0.36), .init(color: .clear, location: 0.37)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing).clipShape(inner)
                }
            outer.strokeBorder(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06), .white.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        }.frame(width: frame.width, height: frame.height)
    }
}

/// Logo phủ kín một phím.
struct ArtworkView: View {
    let art: Artwork
    var back: [Color]?
    var body: some View {
        GeometryReader { g in
            ZStack {
                if !art.full, let back { LinearGradient(colors: back, startPoint: .topLeading, endPoint: .bottomTrailing) } else { art.edge }
                if art.full { Image(uiImage: art.image).resizable().interpolation(.high).scaledToFill() }
                else { Image(uiImage: art.image).resizable().interpolation(.high).scaledToFit().padding(min(g.size.width, g.size.height) * 0.14) }
            }.frame(width: g.size.width, height: g.size.height).clipped()
        }
    }
}

extension DeckButton {
    /// Ứng dụng mà nút này mở, để lấy đúng logo thật.
    var opensApp: AppAction? {
        guard let first = activeActions.first?.action else { return nil }
        switch first {
        case .app(let a) where a.op == .open || a.op == .activate: return a
        case .system(.finder): return AppAction(bundleID: "com.apple.finder")
        case .system(.activityMonitor): return AppAction(bundleID: "com.apple.ActivityMonitor")
        case .system(.systemSettings): return AppAction(bundleID: "com.apple.systempreferences")
        default: return nil
        }
    }
    /// Những biểu tượng quá trừu tượng khi đứng một mình: dùng luôn chữ làm hình.
    private static let vague: Set<String> = [
        "command", "doc.on.clipboard.fill", "arrow.right.square.fill", "square.split.1x2.fill", "square.3.layers.3d", "circle.dashed.inset.filled", "circle.circle.fill",
        "square.3.layers.3d.down.right", "square.stack.3d.down.forward.fill", "text.bubble.fill", "camera.filters", "rectangle.lefthalf.inset.filled",
        "arrow.left.square.fill", "arrow.right.to.line", "arrow.left.to.line", "rectangle.dashed.badge.record", "clock.arrow.circlepath", "line.diagonal",
        "arrow.left.and.right", "arrow.up.square", "eye.fill", "app.fill", "circle.fill", "square.fill",
    ]
    var usesWord: Bool {
        guard !title.isEmpty else { return false }
        switch icon {
        case .none: return true
        case .symbol(let n): return Self.vague.contains(n)
        default: return false
        }
    }
}
