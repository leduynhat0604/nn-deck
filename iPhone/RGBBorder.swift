import NNDeckKit
import os
import SwiftUI
import UIKit

/// Giữ tuỳ chọn RGB, tự lưu, và báo cho viền sáng lên khi bấm nút.
@MainActor @Observable
final class RGBController {
    static let shared = RGBController()
    private static let key = "rgb"
    var settings: RGBSettings {
        didSet { if settings != oldValue, let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: Self.key) } }
    }
    @ObservationIgnored weak var border: RGBBorderUIView?

    private init() {
        settings = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(RGBSettings.self, from: $0) } ?? RGBSettings()
    }
    /// Chỉ thêm một hoạt ảnh Core Animation nên không làm chậm lệnh gửi tới Mac.
    func pulse() { if settings.mode == .reactive { border?.pulse() } }
}

struct RGBBorder: UIViewRepresentable {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeUIView(context: Context) -> RGBBorderUIView {
        let v = RGBBorderUIView()
        RGBController.shared.border = v
        return v
    }
    func updateUIView(_ v: RGBBorderUIView, context: Context) {
        v.apply(RGBController.shared.settings, active: phase == .active, still: reduceMotion)
    }
}

/// Dải LED chạy hoàn toàn trong render server: luồng chính không làm gì giữa các khung hình.
/// Màu là một gradient tròn, vị trí màu tính theo chu vi. Mặt nạ vẽ sẵn (lõi và các lớp sáng) quyết định hình dạng.
final class RGBBorderUIView: UIView {
    static let inset: CGFloat = 6
    private static let loop = 10.0 // giây cho một vòng ở tốc độ 1
    private static let log = Logger(subsystem: "com.duynhat.decklink.phone", category: "rgb")

    private let light = CALayer()        // độ sáng: thở, phản ứng
    private let gradient = CAGradientLayer()
    private let shape = CALayer()        // mặt nạ
    private let core = CALayer()         // lõi trắng nóng
    private var s = RGBSettings(), active = false, still = false
    private var drawn: Drawn?

    private struct Drawn: Equatable { var size: CGSize, glow: Double, thickness: Double, notch: Int, radius: CGFloat }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.5, y: 0)
        light.addSublayer(gradient)
        light.mask = shape
        layer.addSublayer(light)
        layer.addSublayer(core)
        // Xoay thẳng từ ngang trái sang ngang phải không đổi kích thước, nhưng tai thỏ đổi bên.
        for n in [UIDevice.orientationDidChangeNotification, .NSProcessInfoPowerStateDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged), name: n, object: nil)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc nonisolated private func environmentChanged() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            setNeedsLayout()
            animate()
        }
    }

    func apply(_ n: RGBSettings, active a: Bool, still r: Bool) {
        let old = s, moved = a != active || r != still
        s = n; active = a; still = r
        isHidden = n.mode == .off
        if old.glow != n.glow || old.thickness != n.thickness { setNeedsLayout() }
        if moved || old.mode != n.mode || old.color != n.color || old.color2 != n.color2 || old.clockwise != n.clockwise { animate() }
        else if old.speed != n.speed { retime() }
        quietly { layer.opacity = Float(n.brightness) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let d = Drawn(size: bounds.size, glow: s.glow, thickness: s.thickness, notch: notchSide, radius: screenRadius)
        guard d != drawn, bounds.width > 0 else { return }
        let resized = d.size != drawn?.size
        drawn = d
        quietly {
            for l in [light, shape, core] { l.frame = bounds }
            let side = max(bounds.width, bounds.height)
            gradient.frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
            let i = Self.inset
            gradient.locations = RGBGradientEngine.angles(width: bounds.width - 2 * i, height: bounds.height - 2 * i, radius: d.radius - i).map { NSNumber(value: $0) }
            let p = path(d)
            shape.contents = image(d) { c in
                c.setStrokeColor(gray: 1, alpha: 1)
                let reach = 12 + 12 * d.glow
                // Bóng của chính nét vẽ: rộng và mờ trước, hẹp và sáng sau. Nét đè lên nên chỉ quầng sáng được cộng dồn.
                let k = self.traitCollection.displayScale
                for (width, blur, a) in [(1.6, reach * 1.05, 0.9), (1.3, reach * 0.8, 0.8), (1.0, reach * 0.5, 0.8), (1.0, reach * 0.2, 1.0)] where d.glow > 0 {
                    c.saveGState()
                    c.setShadow(offset: .zero, blur: blur * k, color: UIColor(white: 1, alpha: a * min(1, d.glow * 1.4)).cgColor)
                    c.setLineWidth(d.thickness * width)
                    c.setStrokeColor(gray: 1, alpha: width > 1 ? 0.55 : 1)
                    c.addPath(p); c.strokePath()
                    c.restoreGState()
                }
                c.setLineWidth(d.thickness)
                c.addPath(p); c.strokePath()
            }.cgImage
            core.contents = image(d) { c in
                c.setStrokeColor(gray: 1, alpha: 0.12); c.setLineWidth(d.thickness * 0.55); c.addPath(p); c.strokePath()
                c.setStrokeColor(gray: 1, alpha: 0.5); c.setLineWidth(d.thickness * 0.22); c.addPath(p); c.strokePath()
            }.cgImage
        }
        if resized { animate() }
    }

    // MARK: Hoạt ảnh

    private func animate() {
        let ring = RGBGradientEngine.ring(RGBGradientEngine.palette(s)).map { UIColor(red: $0.r, green: $0.g, blue: $0.b, alpha: 1).cgColor }
        let n = ring.count
        func shifted(_ k: Int) -> [CGColor] { (0...n).map { ring[(($0 - k) % n + n) % n] } }
        quietly { gradient.colors = shifted(0); light.opacity = rest; core.opacity = rest }
        for l in [gradient, light, core] as [CALayer] { l.removeAllAnimations() }
        guard active, s.mode != .off, window != nil else { Self.log.notice("paused"); return }
        guard !still else { Self.log.notice("static: reduce motion"); return }
        if s.mode != .single {
            let a = CAKeyframeAnimation(keyPath: "colors")
            a.values = (0...n).map { shifted(s.clockwise ? $0 : -$0) }
            a.duration = Self.loop
            a.repeatCount = .infinity
            a.calculationMode = .linear
            a.preferredFrameRateRange = rate
            gradient.add(a, forKey: "flow")
            retime()
        }
        if s.mode == .breathing {
            for l in [light, core] {
                let b = CABasicAnimation(keyPath: "opacity")
                b.fromValue = 1; b.toValue = 0.18
                b.duration = 2.6 / s.speed
                b.autoreverses = true
                b.repeatCount = .infinity
                b.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                b.preferredFrameRateRange = rate
                l.add(b, forKey: "breathe")
            }
        }
        Self.log.notice("running \(self.s.mode.rawValue, privacy: .public)")
    }

    /// Đổi tốc độ mà không làm nhảy vị trí màu.
    private func retime() {
        guard s.mode != .breathing || gradient.animation(forKey: "flow") != nil else { return }
        let now = CACurrentMediaTime(), t = gradient.convertTime(now, from: nil)
        quietly { gradient.timeOffset = t; gradient.beginTime = now; gradient.speed = Float(s.speed) }
    }

    func pulse() {
        guard active else { return }
        for l in [light, core] {
            let from = l.presentation()?.opacity ?? l.opacity
            let a = CAKeyframeAnimation(keyPath: "opacity")
            a.values = [from, 1, rest]; a.keyTimes = [0, 0.12, 1]; a.duration = 0.75
            a.timingFunctions = [.init(name: .easeOut), .init(name: .easeInEaseOut)]
            a.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120)
            l.add(a, forKey: "pulse")
        }
    }

    private var rest: Float { s.mode == .reactive ? 0.4 : 1 }
    private var rate: CAFrameRateRange {
        ProcessInfo.processInfo.isLowPowerModeEnabled ? .init(minimum: 15, maximum: 30, preferred: 30) : .init(minimum: 30, maximum: 60, preferred: 60)
    }
    private func quietly(_ f: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); f(); CATransaction.commit() }

    // MARK: Hình dạng

    private func image(_ d: Drawn, _ draw: @escaping (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = traitCollection.displayScale
        f.preferredRange = .standard
        return UIGraphicsImageRenderer(size: d.size, format: f).image { draw($0.cgContext) }
    }

    /// Bán kính góc màn hình, đoán theo vùng an toàn (đúng 47 pt trên iPhone 13 Pro).
    private var screenRadius: CGFloat {
        let i = window?.safeAreaInsets ?? .zero
        switch max(i.top, i.left) { case ..<30: return 12; case ..<46: return 40; case ..<55: return 47.3; case ..<60: return 55; default: return 62 }
    }
    /// 0: không có tai thỏ, 1: trên, 2: trái, 3: phải.
    private var notchSide: Int {
        let withNotch: Set = ["iPhone14,2", "iPhone14,3", "iPhone14,4", "iPhone14,5", "iPhone14,7", "iPhone14,8"]
        guard withNotch.contains(DeviceInfo.model), let o = window?.windowScene?.effectiveGeometry.interfaceOrientation else { return 0 }
        return bounds.height > bounds.width ? 1 : o == .landscapeRight ? 2 : 3
    }

    private func path(_ d: Drawn) -> CGPath {
        let w = min(d.size.width, d.size.height), h = max(d.size.width, d.size.height), i = Self.inset
        let upright = d.notch < 2 && d.size.height >= d.size.width
        let box = CGRect(x: 0, y: 0, width: upright ? w : (d.notch == 0 ? h : w), height: upright ? h : (d.notch == 0 ? w : h)).insetBy(dx: i, dy: i)
        var p = Path(roundedRect: box, cornerRadius: max(d.radius - i, 4), style: .continuous).cgPath
        guard d.notch > 0 else { return p }
        // Tai thỏ rộng 162 pt, cao 33 pt; dải đèn đi vòng quanh với khe hở nhỏ và góc lượn mềm.
        let half: CGFloat = 81 + 7, bottom: CGFloat = 33 + 6, r: CGFloat = 20, f: CGFloat = 9, c = w / 2
        let n = CGMutablePath()
        n.move(to: CGPoint(x: c - half - f, y: i))
        n.addArc(tangent1End: CGPoint(x: c - half, y: i), tangent2End: CGPoint(x: c - half, y: bottom), radius: f)
        n.addArc(tangent1End: CGPoint(x: c - half, y: bottom), tangent2End: CGPoint(x: c, y: bottom), radius: r)
        n.addArc(tangent1End: CGPoint(x: c + half, y: bottom), tangent2End: CGPoint(x: c + half, y: i), radius: r)
        n.addArc(tangent1End: CGPoint(x: c + half, y: i), tangent2End: CGPoint(x: c + half + f, y: i), radius: f)
        n.addLine(to: CGPoint(x: c + half + f, y: -20)); n.addLine(to: CGPoint(x: c - half - f, y: -20)); n.closeSubpath()
        p = p.subtracting(n)
        // Hình được dựng ở tư thế dọc rồi xoay theo máy.
        var t = CGAffineTransform.identity
        if d.notch == 2 { t = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w) }       // (x, y) -> (y, w - x)
        if d.notch == 3 { t = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0) }       // (x, y) -> (h - y, x)
        return p.copy(using: &t) ?? p
    }
}
