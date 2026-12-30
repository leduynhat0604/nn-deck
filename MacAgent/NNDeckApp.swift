import AppKit
import SwiftUI

@main
struct NNDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AgentModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.isOnline ? "square.grid.3x3.fill" : "square.grid.3x3")
                .accessibilityLabel(model.isOnline ? "NN Deck đang kết nối" : "NN Deck")
        }
    }
}

/// Cửa sổ chính do AppKit quản lý để luôn mở được, kể cả khi biểu tượng thanh menu bị che.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let openRequest = Notification.Name("com.duynhat.decklink.agent.open")
    static private(set) weak var shared: AppDelegate?
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        Self.shared = self
        // Kiểm thử tự động dùng dữ liệu riêng và được chạy song song.
        let testing = ProcessInfo.processInfo.environment["NNDECK_HOME"] != nil
        if !testing, !resolveDuplicates() { return }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(openRequested), name: Self.openRequest, object: nil)
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !testing, !atLogin, !CommandLine.arguments.contains("-quiet") { open() }
    }

    /// Bấm vào app khi nó đang chạy ngầm.
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { open(); return false }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ n: Notification) { AgentModel.shared.server?.stop() }

    @objc private func openRequested() { open() }

    func open() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MainView(model: .shared)))
            w.title = "NN Deck"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.setContentSize(NSSize(width: 860, height: 580))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("main")
            window = w
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Chỉ hiện trên Dock khi cửa sổ mở; bình thường app nằm ở thanh menu.
    func windowWillClose(_ n: Notification) { NSApp.setActivationPolicy(.accessory) }

    /// Hai bản cùng chạy sẽ tranh cổng và cấu hình. Trả về false nếu bản này phải nhường.
    private func resolveDuplicates() -> Bool {
        let me = NSRunningApplication.current
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").filter { $0 != me }
        guard !others.isEmpty else { return true }
        func installed(_ u: URL?) -> Bool { u?.path.hasPrefix("/Applications/") == true }
        if !installed(Bundle.main.bundleURL) || others.contains(where: { installed($0.bundleURL) }) {
            DistributedNotificationCenter.default().postNotificationName(Self.openRequest, object: nil, deliverImmediately: true)
            NSApp.terminate(nil)
            return false
        }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Có \(others.count) bản NN Deck khác đang chạy"
        a.informativeText = "Đó là bản dựng thử, không phải bản trong Applications. Hãy đóng để iPhone kết nối đúng bản này."
        a.addButton(withTitle: "Đóng bản kia")
        a.addButton(withTitle: "Để nguyên")
        if a.runModal() == .alertFirstButtonReturn { others.forEach { $0.terminate() } }
        return true
    }
}

private struct MenuContent: View {
    let model: AgentModel
    private func open() { AppDelegate.shared?.open() }

    var body: some View {
        if let s = model.server {
            let names = s.devices.devices.filter { s.online[$0.id] != nil }.map(\.name)
            Text(names.isEmpty ? "Chưa có iPhone kết nối" : "Đang kết nối: " + names.joined(separator: ", "))
        }
        if !model.accessibility { Button("⚠︎ Cấp quyền Accessibility…") { model.requestAccessibility(); open() } }
        Divider()
        Button("Mở NN Deck…", action: open).keyboardShortcut("o")
        Button("Ghép thiết bị mới…") { model.beginPairing(); open() }
        Divider()
        Button("Thoát NN Deck") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
