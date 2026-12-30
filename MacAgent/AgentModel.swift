import AppKit
import NNDeckAgentCore
import NNDeckKit
import Observation
import ServiceManagement

/// Nối máy chủ với macOS: quyền Accessibility, tự khởi động, duyệt script, ghi phím.
@MainActor
@Observable
final class AgentModel: AgentHost {
    static let shared = AgentModel()

    let server: AgentServer?
    let fatalError: String?
    private(set) var accessibility = AXIsProcessTrusted()
    private(set) var frontApp: String?
    private(set) var approved: [String: String] // dấu vân tay -> nội dung rút gọn
    var scriptsAllowed: Bool { didSet { UserDefaults.standard.set(scriptsAllowed, forKey: "scriptsAllowed"); server?.broadcastStatus() } }

    @ObservationIgnored private let recorder = HotkeyRecorder()
    private(set) var updateReady = false
    @ObservationIgnored private let updater = Updater()
    @ObservationIgnored private var poll: Task<Void, Never>?

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    private init() {
        let d = UserDefaults.standard
        scriptsAllowed = d.bool(forKey: "scriptsAllowed")
        approved = d.dictionary(forKey: "approvedScripts") as? [String: String] ?? [:]
        let env = ProcessInfo.processInfo.environment
        let home = env["NNDECK_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DeckLinkPro")
        do {
            let config = try ConfigStore(directory: home) { SampleProfiles.all() }
            let devices = try DeviceStore(directory: home, secrets: KeychainStore(service: env["NNDECK_HOME"] == nil ? "DeckLink Pro" : "DeckLink Pro Test"))
            let performer = MacPerformer()
            let s = AgentServer(name: Host.current().localizedName ?? "Mac", version: Self.version,
                                port: env["NNDECK_PORT"].flatMap(UInt16.init) ?? NNDeckInfo.defaultPort,
                                config: config, devices: devices, performer: performer)
            server = s
            fatalError = nil
            s.host = self
            performer.scriptsAllowed = { [weak self] in self?.scriptsAllowed ?? false }
            performer.isApproved = { [weak self] in self?.approved[$0] != nil }
            performer.askApproval = { [weak self] kind, source in await self?.askApproval(kind, source) ?? .deny }
            if let n = config.startupNotice { s.note(n, error: true) }
            s.start()
            if devices.devices.isEmpty { beginPairing() }
        } catch {
            server = nil
            fatalError = error.localizedDescription
        }
        frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self, id != Bundle.main.bundleIdentifier else { return }
                self.frontApp = id
                self.server?.broadcastStatus()
            }
        }
        poll = Task { [weak self] in // macOS không thông báo khi quyền thay đổi
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { return }
                let now = AXIsProcessTrusted()
                if now != self.accessibility {
                    self.accessibility = now
                    self.server?.note(now ? "Đã có quyền Accessibility" : "Mất quyền Accessibility", error: !now)
                    self.server?.broadcastStatus()
                }
                let fresh = self.updater.ready()
                if fresh != self.updateReady { self.updateReady = fresh; self.server?.broadcastStatus() }
            }
        }
    }

    func restartForUpdate() {
        guard updateReady else { return }
        server?.note("Khởi động lại sang bản mới")
        do { try updater.restart() } catch { server?.note("Không khởi động lại được: \(error.localizedDescription)", error: true) }
    }

    var isOnline: Bool { !(server?.online.isEmpty ?? true) }

    // MARK: Ghép đôi

    func beginPairing() {
        server?.beginPairing()
        #if DEBUG
        // Cho kiểm thử tự động đọc PIN; không có trong bản phát hành.
        if let f = ProcessInfo.processInfo.environment["NNDECK_PIN_FILE"], let pin = server?.pairing?.pin {
            try? Data(pin.utf8).write(to: URL(fileURLWithPath: f))
        }
        #endif
    }

    // MARK: Quyền và tự khởi động

    func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    var launchAtLogin: Bool {
        get { access(keyPath: \.launchAtLogin); return SMAppService.mainApp.status == .enabled }
        set {
            withMutation(keyPath: \.launchAtLogin) {
                do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
                catch { server?.note("Không đổi được tự khởi động: \(error.localizedDescription)", error: true) }
            }
        }
    }

    // MARK: Script

    private func askApproval(_ kind: ScriptKind, _ source: String) async -> ScriptDecision {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = kind == .shell ? "Cho phép chạy lệnh Shell?" : "Cho phép chạy AppleScript?"
        a.informativeText = "iPhone đã ghép đôi yêu cầu chạy nội dung dưới đây trên Mac này. Chỉ đồng ý nếu bạn hiểu nó làm gì."
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 140))
        text.string = source
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        let scroll = NSScrollView(frame: text.frame)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        a.accessoryView = scroll
        a.addButton(withTitle: "Từ chối") // mặc định khi bấm Return
        a.addButton(withTitle: "Chỉ lần này")
        a.addButton(withTitle: "Luôn cho phép script này")
        NSApp.activate(ignoringOtherApps: true)
        a.window.level = .floating
        // Không dùng runModal để máy chủ vẫn phản hồi trong lúc chờ.
        let r: NSApplication.ModalResponse = await withCheckedContinuation { c in
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 1), styleMask: [.titled], backing: .buffered, defer: false)
            host.isReleasedWhenClosed = false
            host.title = "NN Deck"
            host.level = .floating
            host.center()
            host.makeKeyAndOrderFront(nil)
            a.beginSheetModal(for: host) { host.close(); c.resume(returning: $0) }
        }
        switch r {
        case .alertThirdButtonReturn:
            approved[MacPerformer.fingerprint(kind, source)] = String(source.prefix(80))
            UserDefaults.standard.set(approved, forKey: "approvedScripts")
            return .always
        case .alertSecondButtonReturn: return .once
        default: return .deny
        }
    }

    func forgetApproval(_ id: String) {
        approved[id] = nil
        UserDefaults.standard.set(approved, forKey: "approvedScripts")
    }

    // MARK: AgentHost

    var status: MacStatus { MacStatus(accessibility: accessibility, scriptsAllowed: scriptsAllowed, frontApp: frontApp, canPasteImage: true, updateReady: updateReady) }
    func listApps() async -> [AppInfo] { AppCatalog.list() }
    func appIcon(path: String) async -> Data? { AppCatalog.icon(path: path) }
    func listShortcuts() async -> [String] { await ShortcutList.names() }
    func recordHotkey() async -> Hotkey? { await recorder.record() }
    func stopRecording() { recorder.cancel() }
}
