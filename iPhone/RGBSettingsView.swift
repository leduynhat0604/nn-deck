import NNDeckKit
import SwiftUI

struct RGBSettingsView: View {
    @Bindable private var rgb = RGBController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func color(_ k: WritableKeyPath<RGBSettings, String>) -> Binding<Color> {
        .init(get: { Color(hex: rgb.settings[keyPath: k]) }, set: { rgb.settings[keyPath: k] = $0.hexString })
    }

    var body: some View {
        let s = rgb.settings
        Form {
            Section {
                Toggle("Bật đèn RGB", isOn: $rgb.settings.enabled).accessibilityIdentifier("rgb-enabled")
                Picker("Chế độ", selection: $rgb.settings.mode) { ForEach(RGBSettings.Mode.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .accessibilityIdentifier("rgb-mode")
            } footer: { Text(reduceMotion ? "Giảm chuyển động đang bật trong iOS nên đèn đứng yên." : s.mode.detail) }
            if s.enabled {
                if s.mode == .single || s.mode == .dual {
                    Section("Màu") {
                        ColorPicker(s.mode == .dual ? "Màu thứ nhất" : "Màu", selection: color(\.color), supportsOpacity: false)
                        if s.mode == .dual { ColorPicker("Màu thứ hai", selection: color(\.color2), supportsOpacity: false) }
                    }
                }
                Section("Ánh sáng") {
                    if s.mode != .single {
                        slider("Tốc độ", $rgb.settings.speed, 0.25...3, String(format: "%.1f×", s.speed), "rgb-speed")
                        Picker("Hướng chạy", selection: $rgb.settings.clockwise) { Text("Thuận chiều").tag(true); Text("Ngược chiều").tag(false) }
                    }
                    slider("Độ sáng", $rgb.settings.brightness, 0.2...1, "\(Int(s.brightness * 100))%", "rgb-brightness")
                    slider("Quầng sáng", $rgb.settings.glow, 0...1, "\(Int(s.glow * 100))%", "rgb-glow")
                    slider("Độ dày viền", $rgb.settings.thickness, 3...5, String(format: "%.1f", s.thickness), "rgb-thickness")
                }
            }
            Section { Toggle("Nút phát sáng", isOn: $rgb.settings.buttonGlow).accessibilityIdentifier("rgb-buttons") }
            Section { Button("Về mặc định") { rgb.settings = RGBSettings() } } footer: { Text("Tuỳ chọn được tự lưu trên iPhone này.") }
        }
        .navigationTitle("Đèn RGB").navigationBarTitleDisplayMode(.inline)
    }

    private func slider(_ t: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ value: String, _ id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(t, value: value).monospacedDigit()
            Slider(value: v, in: r).accessibilityLabel(t).accessibilityIdentifier(id)
        }
    }
}

extension RGBSettings.Mode {
    var title: String {
        switch self {
        case .rainbow: "Cầu vồng"; case .breathing: "Nhịp thở"; case .single: "Một màu"
        case .dual: "Hai màu"; case .reactive: "Phản ứng"; case .off: "Tắt"
        }
    }
    var detail: String {
        switch self {
        case .rainbow: "Toàn bộ dải màu chạy quanh viền."
        case .breathing: "Độ sáng tăng giảm chậm rãi."
        case .single: "Một màu cố định, tiết kiệm pin nhất."
        case .dual: "Hai màu hoà vào nhau và chạy quanh viền."
        case .reactive: "Đèn dịu và bừng sáng mỗi khi bạn bấm nút."
        case .off: "Không có viền sáng."
        }
    }
}
