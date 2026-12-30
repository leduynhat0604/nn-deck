import ImageIO
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Màn hình nghỉ: không chạm một lúc thì trình chiếu ảnh, chạm hoặc đưa tay lại gần thì về đúng chỗ đang dùng.
@MainActor @Observable
final class RestScreen {
    static let shared = RestScreen()
    enum Key { static let on = "restOn", after = "restAfter", slide = "restSlide", shuffle = "restShuffle", clock = "restClock", level = "restLevel", camera = "restCamera", album = "restAlbum" }
    static let defaults: [String: Any] = [Key.on: true, Key.after: 30, Key.slide: 15, Key.shuffle: true, Key.clock: true, Key.level: 0.8, Key.camera: false, Key.album: false]

    private(set) var resting = false
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var last = Date()
    @ObservationIgnored private var holds: Set<UUID> = []
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored let sensor = HandSensor()
    @ObservationIgnored private let watched = NSHashTable<UIWindow>.weakObjects()

    private init() {
        let d = UserDefaults.standard
        d.register(defaults: Self.defaults)
        // Một lần duy nhất: đưa máy đã lưu thời gian chờ cũ về 30 giây. Sau đó người dùng chỉnh sao giữ vậy.
        if !d.bool(forKey: "restAfter30") { d.removeObject(forKey: Key.after); d.set(true, forKey: "restAfter30") }
        NotificationCenter.default.addObserver(forName: UITextField.textDidChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { RestScreen.shared.touched() } }
        NotificationCenter.default.addObserver(forName: UITextView.textDidChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { RestScreen.shared.touched() } }
    }

    func touched() { last = Date() }
    func hold(_ id: UUID, _ on: Bool) { if on { holds.insert(id) } else { holds.remove(id) }; touched() }

    func active() {
        touched()
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    func inactive() { watch?.cancel(); watch = nil; end(animated: false) }

    private var scene: UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive } }

    private func tick() {
        for w in scene?.windows ?? [] where w !== window && !watched.contains(w) { watched.add(w); w.addGestureRecognizer(TouchWatcher()) }
        let d = UserDefaults.standard
        guard !resting, holds.isEmpty, d.bool(forKey: Key.on), Date().timeIntervalSince(last) >= max(3, d.double(forKey: Key.after)) else { return }
        begin()
    }

    /// Dùng cửa sổ riêng nằm trên mọi bảng đang mở, nên lần chạm để thoát không bao giờ lọt xuống phím bên dưới.
    func begin() {
        guard !resting, let scene else { return }
        scene.windows.forEach { $0.endEditing(true) }
        let w = UIWindow(windowScene: scene)
        w.windowLevel = .alert + 1
        w.backgroundColor = .black
        w.overrideUserInterfaceStyle = .dark
        w.rootViewController = UIHostingController(rootView: RestView())
        w.alpha = 0
        w.isHidden = false
        window = w
        resting = true
        UIView.animate(withDuration: 0.8) { w.alpha = 1 }
        sensor.start(camera: UserDefaults.standard.bool(forKey: Key.camera)) { [weak self] in self?.end() }
    }

    func end(animated: Bool = true) {
        guard resting else { return }
        resting = false
        touched()
        sensor.stop()
        let w = window
        window = nil
        // Giữ cửa sổ thêm một nhịp để nuốt nốt lần chạm đang diễn ra.
        UIView.animate(withDuration: animated ? 0.3 : 0, animations: { w?.alpha = 0.02 }) { _ in w?.isHidden = true; w?.rootViewController = nil }
    }
}

/// Chỉ ghi nhận có chạm, không giữ lại và không làm chậm thao tác nào.
private final class TouchWatcher: UIGestureRecognizer {
    init() { super.init(target: nil, action: nil); cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent) { RestScreen.shared.touched(); state = .failed }
}

extension View {
    /// Màn hình này đang được xem hoặc nghe dù không ai chạm, nên không nghỉ.
    func staysAwake(_ on: Bool = true) -> some View { modifier(StaysAwake(on: on)) }
}
private struct StaysAwake: ViewModifier {
    let on: Bool
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.onChange(of: on, initial: true) { _, v in RestScreen.shared.hold(id, v) }
            .onAppear { RestScreen.shared.hold(id, on) }.onDisappear { RestScreen.shared.hold(id, false) }
    }
}

// MARK: Ảnh

enum Slide: Hashable {
    case file(URL), asset(PHAsset)

    func load(_ side: CGFloat) async -> UIImage? {
        switch self {
        case .file(let u): return await Task.detached { RestPhotos.downsample(CGImageSourceCreateWithURL(u as CFURL, nil), side).map { UIImage(cgImage: $0) } }.value
        case .asset(let a):
            let o = PHImageRequestOptions()
            o.deliveryMode = .highQualityFormat; o.resizeMode = .exact; o.isNetworkAccessAllowed = true
            let k = side / CGFloat(max(a.pixelWidth, a.pixelHeight, 1)), size = CGSize(width: CGFloat(a.pixelWidth) * min(k, 1), height: CGFloat(a.pixelHeight) * min(k, 1))
            return await withCheckedContinuation { c in PHImageManager.default().requestImage(for: a, targetSize: size, contentMode: .aspectFit, options: o) { i, _ in c.resume(returning: i) } }
        }
    }
}

/// Ảnh người dùng chọn được chép vào app ở cỡ màn hình, nên xoá ảnh gốc hay mất mạng vẫn chiếu được.
@MainActor @Observable
final class RestPhotos {
    static let shared = RestPhotos()
    private(set) var files: [URL] = []
    private(set) var adding = 0
    private let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("RestPhotos")

    private init() { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); reload() }
    private func reload() { files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent } }

    /// Trả về số ảnh không đọc được.
    func add(_ load: [() async -> Data?]) async -> Int {
        var bad = 0
        adding += load.count
        for l in load {
            let to = dir.appendingPathComponent(String(format: "%.3f-%@.jpg", Date().timeIntervalSince1970, String(UUID().uuidString.prefix(6))))
            if let d = await l(), await Task.detached(operation: { Self.save(d, to) }).value { reload() } else { bad += 1 }
            adding -= 1
        }
        return bad
    }
    func remove(_ u: URL) { try? FileManager.default.removeItem(at: u); reload() }

    nonisolated private static func save(_ d: Data, _ to: URL) -> Bool {
        guard let i = downsample(CGImageSourceCreateWithData(d as CFData, nil), 2700), let out = CGImageDestinationCreateWithURL(to as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(out, i, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(out)
    }
    nonisolated static func downsample(_ s: CGImageSource?, _ side: CGFloat) -> CGImage? {
        guard let s else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }

    static var albumAllowed: Bool { [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }
    static func album() -> [PHAsset] {
        guard albumAllowed, let c = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil).firstObject else { return [] }
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.fetchLimit = 500
        var l: [PHAsset] = []
        PHAsset.fetchAssets(in: c, options: o).enumerateObjects { a, _, _ in l.append(a) }
        return l
    }
    func slides() -> [Slide] {
        let d = UserDefaults.standard
        var l = files.map(Slide.file)
        if d.bool(forKey: RestScreen.Key.album) { l += Self.album().map(Slide.asset) }
        return d.bool(forKey: RestScreen.Key.shuffle) ? l.shuffled() : l
    }
}

// MARK: Trình chiếu

private struct RestView: View {
    @AppStorage(RestScreen.Key.slide) private var seconds = 15
    @AppStorage(RestScreen.Key.clock) private var clock = true
    @AppStorage(RestScreen.Key.level) private var level = 0.8
    @State private var shown: (n: Int, image: UIImage)?
    @State private var empty = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                if let shown { photo(shown.image, g.size).id(shown.n).transition(.opacity) }
                Color.black.opacity(1 - level).allowsHitTesting(false)
                if clock || empty { TimelineView(.everyMinute) { c in face(c.date, g.size) } }
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in RestScreen.shared.end() })
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .accessibilityElement(children: .ignore).accessibilityLabel("Màn hình nghỉ").accessibilityHint("Chạm để quay lại").accessibilityAddTraits(.isButton)
        .accessibilityValue(empty ? "Chưa có ảnh" : "Ảnh \(shown?.n ?? 0)").accessibilityIdentifier("rest")
        .accessibilityAction { RestScreen.shared.end() }
        .task { await play() }
    }

    private func play() async {
        var list = RestPhotos.shared.slides(), i = 0, n = 0, failed = 0
        while !Task.isCancelled {
            guard !list.isEmpty, failed < list.count else { empty = true; return }
            if i >= list.count { list = RestPhotos.shared.slides(); i = 0; continue }
            let img = await list[i].load(2700)
            i += 1
            guard !Task.isCancelled else { return }
            guard let img else { failed += 1; continue }
            failed = 0; n += 1
            if list.count > 1 { RestScreen.shared.sensor.settle() }
            withAnimation(.easeInOut(duration: 1.2)) { shown = (n, img) }
            if list.count == 1 { return }
            try? await Task.sleep(for: .seconds(max(3, seconds)))
        }
    }

    /// Ảnh cùng chiều với máy thì phủ kín; khác chiều thì hiện trọn ảnh trên nền mờ của chính nó, không cắt mất người.
    @ViewBuilder private func photo(_ i: UIImage, _ s: CGSize) -> some View {
        let a = i.size.width / max(i.size.height, 1), same = (a >= 1) == (s.width >= s.height)
        ZStack {
            Image(uiImage: i).resizable().scaledToFill().frame(width: s.width, height: s.height).clipped()
                .blur(radius: same ? 0 : 40, opaque: true).overlay(Color.black.opacity(same ? 0 : 0.35))
            if !same { Image(uiImage: i).resizable().scaledToFit().frame(width: s.width, height: s.height) }
        }
    }

    /// Đồng hồ đổi chỗ mỗi phút để không in hằn lên màn hình OLED.
    private func face(_ d: Date, _ s: CGSize) -> some View {
        let m = Int(d.timeIntervalSince1970 / 60), wide = s.width > s.height
        let spots: [Alignment] = empty ? [.center] : [.bottomLeading, .topLeading, .topTrailing, .bottomTrailing]
        let drift = CGSize(width: CGFloat(m * 7 % 25) - 12, height: CGFloat(m * 11 % 25) - 12)
        return VStack(alignment: .leading, spacing: 0) {
            Text(d, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)).font(.system(size: empty ? 92 : 64, weight: .thin)).monospacedDigit()
            Text(d.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "vi_VN"))).capitalizedFirst).font(.system(size: 17, weight: .medium))
            if empty { Text("Thêm ảnh trong Cài đặt, mục Màn hình nghỉ").font(.system(size: 13)).opacity(0.7).padding(.top, 8) }
        }
        .foregroundStyle(.white.opacity(0.85)).shadow(color: .black.opacity(0.6), radius: 8)
        .offset(drift)
        .padding(.horizontal, wide ? 84 : 36).padding(.vertical, wide ? 34 : 84)
        .frame(width: s.width, height: s.height, alignment: spots[m % spots.count])
        .animation(.easeInOut(duration: 1.5), value: m)
    }
}

private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
