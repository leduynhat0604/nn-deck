import NNDeckKit
import SwiftUI
import UIKit

@main
struct NNDeckApp: App {
    @State private var client = NNDeckApp.makeClient()
    @Environment(\.scenePhase) private var phase
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage(RestScreen.Key.on) private var restOn = true

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(client)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
        .onChange(of: phase, initial: true) { _, p in
            switch p {
            case .active: client.start(); UIApplication.shared.isIdleTimerDisabled = keepAwake || restOn; RestScreen.shared.active()
            case .background: client.stop(); RestScreen.shared.inactive()
            default: break
            }
        }
        .onChange(of: keepAwake || restOn) { _, v in UIApplication.shared.isIdleTimerDisabled = v }
    }

    private static func makeClient() -> DeckClient {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DeckLink")
        let keychain = KeychainStore(service: "DeckLink")
        #if DEBUG
        if CommandLine.arguments.contains("-reset") { // chỉ dùng cho kiểm thử tự động
            try? FileManager.default.removeItem(at: dir)
            keychain.delete("device-id")
        }
        #endif
        return DeckClient(directory: dir, secrets: keychain, deviceName: DeviceInfo.name, model: DeviceInfo.identifier,
                          appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")
    }
}

enum DeviceInfo {
    static let identifier: String = {
        if let s = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return s }
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()
    /// Mã máy, kể cả khi chạy trên trình giả lập.
    static let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? identifier
    static let name: String = {
        let known = ["iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max", "iPhone14,4": "iPhone 13 mini", "iPhone14,5": "iPhone 13",
                     "iPhone15,2": "iPhone 14 Pro", "iPhone16,1": "iPhone 15 Pro", "iPhone17,1": "iPhone 16 Pro", "iPhone18,1": "iPhone 17 Pro",
                     "iPhone19,2": "iPhone 18 Pro"]
        return known[identifier] ?? UIDevice.current.name
    }()
}

struct RootView: View {
    @Environment(DeckClient.self) private var client
    var body: some View {
        ZStack {
            Theme.base.ignoresSafeArea()
            if client.mac == nil { ConnectView() } else { DeckView() }
        }
        .background { if ProcessInfo.processInfo.environment["NNDECK_METRICS"] != nil { ScreenMetrics() } }
        .overlay { RGBBorder().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true) }
        .overlay(alignment: .top) { ToastView() }
    }
}

/// Đo màn hình thật khi cần: in ra kích thước, vùng an toàn và tần số quét. Chỉ chạy khi mở app kèm biến NNDECK_METRICS.
private struct ScreenMetrics: View {
    var body: some View {
        GeometryReader { g in
            Color.clear.onChange(of: "\(g.size) \(g.safeAreaInsets)", initial: true) { _, s in
                print("METRICS \(DeviceInfo.identifier) \(s) \(UIScreen.main.maximumFramesPerSecond) Hz"); fflush(stdout)
            }
        }
    }
}

private struct ToastView: View {
    @Environment(DeckClient.self) private var client
    var body: some View {
        ZStack {
            if let t = client.toast {
                Text(t).font(.footnote.weight(.medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 24).padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { client.toast = nil }
                    .accessibilityIdentifier("toast")
                    .task(id: t) {
                        try? await Task.sleep(for: .seconds(3.5))
                        if !Task.isCancelled, client.toast == t { client.toast = nil }
                    }
            }
        }
        .animation(.snappy(duration: 0.25), value: client.toast)
    }
}
