import Foundation

/// Tuỳ chọn đèn RGB, lưu riêng trên từng iPhone.
public struct RGBSettings: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable { case rainbow, breathing, single, dual, reactive, off }
    public var mode: Mode = .rainbow
    /// Chế độ được bật lại khi người dùng gạt công tắc.
    public var lastMode: Mode = .rainbow
    public var speed = 1.0          // 0.25...3
    public var brightness = 0.9     // 0.2...1
    public var glow = 0.6           // 0...1
    public var thickness = 4.0      // 3...5 pt
    public var clockwise = true
    public var buttonGlow = true
    public var color = "#00E5FF"    // một màu, hoặc màu thứ nhất của chế độ hai màu
    public var color2 = "#FF2D95"

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), d = RGBSettings()
        mode = (try? c.decode(Mode.self, forKey: .mode)) ?? d.mode
        lastMode = (try? c.decode(Mode.self, forKey: .lastMode)) ?? d.lastMode
        speed = ((try? c.decode(Double.self, forKey: .speed)) ?? d.speed).clamped(to: 0.25...3)
        brightness = ((try? c.decode(Double.self, forKey: .brightness)) ?? d.brightness).clamped(to: 0.2...1)
        glow = ((try? c.decode(Double.self, forKey: .glow)) ?? d.glow).clamped(to: 0...1)
        thickness = ((try? c.decode(Double.self, forKey: .thickness)) ?? d.thickness).clamped(to: 3...5)
        clockwise = (try? c.decode(Bool.self, forKey: .clockwise)) ?? d.clockwise
        buttonGlow = (try? c.decode(Bool.self, forKey: .buttonGlow)) ?? d.buttonGlow
        color = (try? c.decode(String.self, forKey: .color)) ?? d.color
        color2 = (try? c.decode(String.self, forKey: .color2)) ?? d.color2
    }

    public var enabled: Bool {
        get { mode != .off }
        set { if newValue { if mode == .off { mode = lastMode == .off ? .rainbow : lastMode } } else if mode != .off { lastMode = mode; mode = .off } }
    }
}

/// Phần tính toán của dải LED: màu liền mạch và vị trí theo đúng chu vi, không phụ thuộc giao diện.
public enum RGBGradientEngine {
    public struct RGB: Equatable, Sendable {
        public var r, g, b: Double
        public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
        public init(hex: String) {
            let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
            self.init(Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255)
        }
    }

    /// Cyan, xanh đậm, tím, hồng, đỏ, cam, vàng, lục, rồi về cyan.
    public static let spectrum = ["#00E5FF", "#1440FF", "#9D00FF", "#FF1FA2", "#FF1A2E", "#FF7A00", "#FFE100", "#2BFF4A"].map(RGB.init(hex:))
    /// Số điểm màu quanh viền. Hoạt ảnh dịch từng điểm một và nội suy ở giữa.
    public static let stops = 72

    public static func palette(_ s: RGBSettings) -> [RGB] {
        switch s.mode {
        case .single: [RGB(hex: s.color)]
        case .dual: [RGB(hex: s.color), RGB(hex: s.color2)]
        default: spectrum
        }
    }

    /// `stops` màu cách đều chu vi. Màu cuối nối liền về màu đầu.
    public static func ring(_ palette: [RGB], count: Int = stops) -> [RGB] {
        guard !palette.isEmpty else { return [] }
        return (0..<count).map { i in
            let x = Double(i) / Double(count) * Double(palette.count), k = Int(x), t = x - Double(k)
            let a = palette[k % palette.count], b = palette[(k + 1) % palette.count]
            // Trộn theo năng lượng sáng để điểm giữa hai màu không bị xỉn.
            func mix(_ p: Double, _ q: Double) -> Double { pow(pow(p, 2.2) * (1 - t) + pow(q, 2.2) * t, 1 / 2.2) }
            return RGB(mix(a.r, b.r), mix(a.g, b.g), mix(a.b, b.b))
        }
    }

    /// Góc (0...1, từ đỉnh giữa, theo chiều kim đồng hồ) của các điểm cách đều nhau trên chu vi chữ nhật bo góc.
    /// Nhờ vậy ánh sáng chạy đều tốc độ ở cả cạnh dài lẫn cạnh ngắn.
    public static func angles(width w: Double, height h: Double, radius: Double, count: Int = stops) -> [Double] {
        guard w > 0, h > 0 else { return (0...count).map { Double($0) / Double(count) } }
        let r = min(max(radius, 0), min(w, h) / 2), a = w / 2 - r, b = h / 2 - r, q = Double.pi / 2 * r
        let parts = [a, q, 2 * b, q, 2 * a, q, 2 * b, q, a], total = parts.reduce(0, +)
        return (0...count).map { i in
            if i == 0 { return 0 }
            if i == count { return 1 }
            var d = total * Double(i) / Double(count), k = 0
            while k < parts.count - 1, d > parts[k] { d -= parts[k]; k += 1 }
            let u = r > 0 ? d / r : 0
            let (x, y): (Double, Double) = switch k { // gốc ở tâm, y hướng lên
            case 0: (d, h / 2)
            case 1: (a + r * sin(u), b + r * cos(u))
            case 2: (w / 2, b - d)
            case 3: (a + r * cos(u), -b - r * sin(u))
            case 4: (a - d, -h / 2)
            case 5: (-a - r * sin(u), -b - r * cos(u))
            case 6: (-w / 2, -b + d)
            case 7: (-a - r * cos(u), b + r * sin(u))
            default: (-a + d, h / 2)
            }
            let t = atan2(x, y) / (2 * .pi)
            return t < 0 ? t + 1 : t
        }
    }
}
