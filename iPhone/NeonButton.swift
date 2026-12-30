import SwiftUI
import UIKit

/// Màu nhấn neon suy ra từ màu nút đã lưu, nên cấu hình cũ dùng được ngay.
enum Neon {
    /// Nền đặc màu cho phím hành động, đủ tối để hình trắng nổi rõ.
    static func fill(_ hex: String) -> [Color] {
        let (r, g, b) = Color.components(hex)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        if s < 0.3 { return [Color(hue: 0.61, saturation: 0.16, brightness: 0.42), Color(hue: 0.61, saturation: 0.22, brightness: 0.22)] }
        // Vàng, lục và lam ngọc sáng hơn các màu khác ở cùng độ chói nên phải hạ bớt.
        let bright = h > 0.08 && h < 0.53 ? 0.68 : 0.86
        return [Color(hue: h, saturation: 0.78, brightness: bright), Color(hue: h, saturation: 0.9, brightness: bright * 0.62)]
    }
    static func accent(_ hex: String) -> UIColor {
        let (r, g, b) = Color.components(hex)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        if s < 0.3 { return UIColor(hue: 0.61, saturation: 0.28, brightness: v > 0.7 ? 1 : 0.78, alpha: 1) }
        return UIColor(hue: h, saturation: min(max(s, 0.62), 0.88), brightness: 1, alpha: 1)
    }
}

/// Quầng sáng vẽ sẵn thành ảnh co giãn được. Bóng SwiftUI trên 15 nút sẽ bắt GPU làm mờ lại ở mỗi khung hình của viền RGB.
@MainActor
enum GlowEffect {
    static let spread: CGFloat = 14
    private static let cache = NSCache<NSString, UIImage>()
    static func image(_ hex: String, radius: CGFloat, strong: Bool) -> UIImage {
        let key = "\(hex)|\(Int(radius))|\(strong)" as NSString
        if let i = cache.object(forKey: key) { return i }
        let side = radius * 2 + 12, full = side + spread * 2, color = Neon.accent(hex), cap = spread + radius + 4
        let f = UIGraphicsImageRendererFormat()
        f.scale = 3
        let img = UIGraphicsImageRenderer(size: CGSize(width: full, height: full), format: f).image { x in
            let c = x.cgContext, p = UIBezierPath(roundedRect: CGRect(x: spread, y: spread, width: side, height: side).insetBy(dx: 1, dy: 1), cornerRadius: radius)
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(strong ? 3 : 1.5)
            for (blur, a) in strong ? [(13.0, 1.0), (7.0, 1.0)] : [(11.0, 0.75), (4.0, 0.5)] {
                c.setShadow(offset: .zero, blur: blur * 3, color: color.withAlphaComponent(a).cgColor)
                c.addPath(p.cgPath); c.strokePath()
            }
        }.resizableImage(withCapInsets: UIEdgeInsets(top: cap, left: cap, bottom: cap, right: cap), resizingMode: .stretch)
        cache.setObject(img, forKey: key)
        return img
    }
}

struct GlowLayer: View {
    let hex: String, radius: CGFloat
    var strong = false
    var body: some View {
        Image(uiImage: GlowEffect.image(hex, radius: radius, strong: strong)).padding(-GlowEffect.spread).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Nhấn: thu nhỏ nhẹ và bừng sáng, rồi trở lại êm. Chỉ là hình ảnh, lệnh đã được gửi độc lập.
struct NeonPressStyle: ButtonStyle {
    let hex: String, radius: CGFloat
    var onPress: (Bool) -> Void = { _ in }
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .overlay { GlowLayer(hex: hex, radius: radius, strong: true).opacity(c.isPressed ? 1 : 0) }
            .brightness(c.isPressed ? 0.08 : 0)
            .scaleEffect(c.isPressed ? 0.94 : 1)
            .animation(c.isPressed ? .easeOut(duration: 0.05) : .spring(duration: 0.45, bounce: 0.25), value: c.isPressed)
            .onChange(of: c.isPressed) { _, p in onPress(p) }
    }
}
