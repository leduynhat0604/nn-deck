import NNDeckKit
import SwiftUI

/// Mặt nút: màu nền, biểu tượng, tên và trạng thái chạy.
struct KeyFace: View {
    let button: DeckButton
    let frame: CGSize
    var state: RunState?
    var dimmed = false
    @Environment(DeckClient.self) private var client

    init(button: DeckButton, size: CGFloat, state: RunState? = nil) { self.init(button: button, frame: CGSize(width: size, height: size), state: state) }
    init(button: DeckButton, frame: CGSize, state: RunState? = nil, dimmed: Bool = false) {
        self.button = button; self.frame = frame; self.state = state; self.dimmed = dimmed
    }

    @AppStorage("showNames") private var showNames = false

    static func radius(_ f: CGSize) -> CGFloat { KeyCap<EmptyView>.radius(f) }
    private var size: CGFloat { min(frame.width, frame.height) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.radius(frame), style: .continuous) }
    private var image: UIImage? { if case .image(let id) = button.icon { return ImageCache.image(id, client) } else { return nil } }
    private var hasTitle: Bool { showNames && button.showTitle && !button.title.isEmpty && !button.usesWord }

    /// Logo thật của ứng dụng mà nút mở, hoặc ảnh người dùng chọn.
    private var artwork: Artwork? {
        if case .image(let id) = button.icon { return image.map { Artwork.make(id, $0) } }
        guard case .symbol = button.icon, let app = button.opensApp.flatMap(client.installed) else { return nil }
        guard let d = client.appIcons[app.path], !d.isEmpty else { return nil }
        let key = "\(app.path)|\(d.count)"
        return UIImage(data: d).map { Artwork.make(key, $0) }
    }

    var body: some View {
        ZStack {
            if RGBController.shared.settings.buttonGlow, !dimmed { GlowLayer(hex: button.color, radius: Self.radius(frame)).opacity(0.55) }
            KeyCap(frame: frame) {
                ZStack {
                    if let artwork { ArtworkView(art: artwork, back: { if case .image = button.icon { Neon.fill(button.color) } else { nil } }()) } else {
                        LinearGradient(colors: Neon.fill(button.color), startPoint: .topLeading, endPoint: .bottomTrailing)
                        glyph.foregroundStyle(.white).shadow(color: .black.opacity(0.25), radius: 2, y: 1).offset(y: hasTitle ? -size * 0.08 : 0)
                    }
                    if hasTitle {
                        Text(button.title).font(.system(size: min(max(size * 0.115, 10), 15), weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 6).padding(.vertical, 4).frame(maxWidth: .infinity)
                            .background(.black.opacity(0.6)).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            overlay
        }
        .frame(width: frame.width, height: frame.height)
        .opacity(dimmed ? 0.45 : 1)
        .contentShape(shape)
        .onAppear(perform: loadLogo)
        .onChange(of: client.apps.count) { loadLogo() }
        .onChange(of: client.isOnline) { loadLogo() }
    }
    private func loadLogo() { if case .symbol = button.icon, let a = button.opensApp.flatMap(client.installed) { client.requestIcon(a.path) } }

    @ViewBuilder private var glyph: some View {
        let g = size * (hasTitle ? 0.42 : 0.52)
        if button.usesWord {
            Text(button.title).font(.system(size: size * 0.25, weight: .heavy, design: .rounded)).multilineTextAlignment(.center)
                .lineLimit(3).minimumScaleFactor(0.45).padding(size * 0.09)
        } else {
            switch button.icon {
            case .symbol(let n): Image(systemName: n).resizable().scaledToFit().fontWeight(.semibold).frame(width: g, height: g)
            case .emoji(let e): Text(e).font(.system(size: g * 1.15))
            case .image: ProgressView()
            case .none: EmptyView()
            }
        }
    }

    @ViewBuilder private var overlay: some View {
        switch state {
        case .running(let i, let n):
            shape.strokeBorder(Theme.accent, lineWidth: 2.5)
            badge { HStack(spacing: 3) { Image(systemName: "stop.fill"); Text("\(i)/\(n)").monospacedDigit() } }
        case .waitingApproval:
            shape.strokeBorder(.orange, lineWidth: 2.5)
            badge { Text("Duyệt trên Mac") }
        case .done: shape.strokeBorder(.green, lineWidth: 2.5)
        case .failed:
            shape.strokeBorder(.red, lineWidth: 2.5)
            badge { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow) }
        case .cancelled: badge { Text("Đã dừng") }
        case nil:
            if !button.activeLongPress.isEmpty {
                Circle().fill(.white.opacity(0.55)).frame(width: 5, height: 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(size * 0.1)
            }
        }
    }

    private func badge<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        v().font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.black.opacity(0.72), in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(5)
    }

    var accessibilityState: String {
        switch state {
        case .running: "Đang chạy"
        case .waitingApproval: "Chờ duyệt trên Mac"
        case .done: "Xong"
        case .failed(let m): "Lỗi: \(m)"
        case .cancelled: "Đã dừng"
        case nil: ""
        }
    }
}

struct PressStyle: ButtonStyle {
    var onPress: (Bool) -> Void = { _ in }
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .brightness(c.isPressed ? 0.12 : 0)
            .scaleEffect(c.isPressed ? 0.93 : 1)
            .animation(c.isPressed ? .easeOut(duration: 0.04) : .spring(duration: 0.25, bounce: 0.35), value: c.isPressed)
            .onChange(of: c.isPressed) { _, p in onPress(p) }
    }
}

/// Nút ở chế độ sử dụng: chạm, giữ, hoặc giữ phím trên Mac.
struct LiveKey: View {
    let button: DeckButton
    let frame: CGSize
    var owner: UUID?
    let run: (Bool) -> Void // true = giữ lâu
    @Environment(DeckClient.self) private var client
    @State private var longTask: Task<Void, Never>?
    @State private var consumed = false

    private var isLocal: Bool { let a = button.activeActions; return !a.isEmpty && a.allSatisfy(\.action.isNavigation) }

    var body: some View {
        let face = KeyFace(button: button, frame: frame, state: client.runs[button.id], dimmed: !client.isOnline && !isLocal)
        Button {
            if consumed { consumed = false; return }
            if button.holdHotkey == nil { run(false) }
        } label: { face }
        .buttonStyle(NeonPressStyle(hex: button.color, radius: KeyFace.radius(frame)) { down in down ? began() : ended() })
        .onDisappear { ended() }
        .accessibilityLabel(button.title.isEmpty ? "Nút" : button.title)
        .accessibilityValue(face.accessibilityState)
        .accessibilityIdentifier("key-\(button.title)")
        .accessibilityAction(named: "Giữ") { if !button.activeLongPress.isEmpty { run(true) } }
    }

    private func began() {
        Haptics.press()
        consumed = false
        if button.holdHotkey != nil { client.press(button, gesture: .down, in: owner) }
        RGBController.shared.pulse()
        guard !button.activeLongPress.isEmpty else { return }
        longTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            consumed = true
            Haptics.long()
            run(true)
        }
    }
    private func ended() {
        longTask?.cancel()
        longTask = nil
        if button.holdHotkey != nil, client.isOnline { client.press(button, gesture: .up, in: owner) }
    }
}
