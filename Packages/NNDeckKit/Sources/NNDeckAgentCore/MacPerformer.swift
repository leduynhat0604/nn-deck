import AppKit
import CryptoKit
import NNDeckKit

public enum ScriptKind: String, Codable, Sendable { case shell, appleScript }
public enum ScriptDecision: Sendable { case always, once, deny }

/// Thực thi action thật trên macOS.
@MainActor
public final class MacPerformer: ActionPerforming {
    private let keys = KeySender()
    private let midi = MIDIOut()

    /// Script chỉ chạy khi người dùng đã bật trên Mac, và mỗi nội dung script phải được duyệt tại Mac.
    public var scriptsAllowed: () -> Bool = { false }
    public var isApproved: (String) -> Bool = { _ in false }
    public var remember: (String) -> Void = { _ in }
    public var askApproval: (ScriptKind, String) async -> ScriptDecision = { _, _ in .deny }

    public init() {}

    public static func fingerprint(_ kind: ScriptKind, _ source: String) -> String {
        Data(SHA256.hash(data: Data("\(kind.rawValue)\n\(source)".utf8))).hex
    }

    // MARK: ActionPerforming

    public func holdDown(_ h: Hotkey) throws { try keys.down(h) }
    public func release(_ h: Hotkey) { keys.up(h) }
    public func pasteImage(_ data: Data) async throws { try await keys.pasteImage(data) }

    public func focus(bundleID: String) async throws {
        if AppCatalog.matches(NSWorkspace.shared.frontmostApplication?.bundleIdentifier, bundleID) { return }
        guard let app = AppCatalog.running(bundleID) else {
            let name = AppCatalog.url(bundleID)?.deletingPathExtension().lastPathComponent ?? bundleID
            throw AgentError("\(name) chưa mở, nên phím tắt không được gửi.")
        }
        try await activate(app)
    }

    private func activate(_ app: NSRunningApplication) async throws {
        if let url = app.bundleURL {
            let c = NSWorkspace.OpenConfiguration()
            c.activates = true
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: c)
        } else {
            app.activate()
        }
        for _ in 0..<40 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                try await Task.sleep(for: .milliseconds(60)) // cửa sổ nhận bàn phím sau khi app lên trước một chút
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw AgentError("Không đưa được \(app.localizedName ?? "ứng dụng") lên phía trước.")
    }

    public func perform(_ action: DeckAction, context: ActionContext) async throws {
        switch action {
        case .hotkey(let h): try await keys.tap(h)
        case .text(let t):
            let s = Self.expand(t.text)
            t.method == .paste ? try await keys.paste(s) : try await keys.type(s)
            if t.pressReturn { try await keys.tap(Hotkey("return")) }
        case .clipboard(let c): try await clipboard(c)
        case .app(let a): try await app(a)
        case .web(let w):
            guard !w.urls.isEmpty else { throw AgentError("Chưa có địa chỉ website.") }
            for raw in w.urls {
                guard let u = WebAction.normalize(raw) else { throw AgentError("Địa chỉ không hợp lệ: \(raw)") }
                guard NSWorkspace.shared.open(u) else { throw AgentError("Không mở được \(raw)") }
            }
        case .system(let s): try await system(s)
        case .menu(let m):
            guard let front = NSWorkspace.shared.frontmostApplication else { throw AgentError("Không có ứng dụng nào ở phía trước.") }
            try MenuClicker.click(m.path, in: front)
        case .appleScript(let s): try await script(.appleScript, s.source, context)
        case .shell(let s): try await script(.shell, s.source, context)
        case .shortcut(let s):
            guard !s.name.isEmpty else { throw AgentError("Chưa chọn Shortcut.") }
            let r = try await ProcessRunner.run("/usr/bin/shortcuts", ["run", s.name], timeout: 120)
            guard r.status == 0 else { throw AgentError("Shortcut “\(s.name)” lỗi: \(r.output.prefix(200))") }
        case .midi(let m): try await midi.perform(m)
        case .http(let h): try await http(h)
        case .wait, .navigate: break // do ActionRunner xử lý
        case .unsupported(let t, _): throw AgentError("Loại action “\(t)” cần phiên bản NN Deck mới hơn trên Mac.")
        }
    }

    // MARK: Chi tiết

    static func expand(_ s: String, now: Date = Date(), clipboard: String? = nil) -> String {
        guard s.contains("{{") else { return s }
        func f(_ p: String) -> String {
            let d = DateFormatter()
            d.locale = Locale(identifier: "en_US_POSIX")
            d.dateFormat = p
            return d.string(from: now)
        }
        return s.replacingOccurrences(of: "{{date}}", with: f("dd/MM/yyyy"))
            .replacingOccurrences(of: "{{isodate}}", with: f("yyyy-MM-dd"))
            .replacingOccurrences(of: "{{time}}", with: f("HH:mm"))
            .replacingOccurrences(of: "{{clipboard}}", with: clipboard ?? NSPasteboard.general.string(forType: .string) ?? "")
    }

    private func clipboard(_ c: ClipboardAction) async throws {
        let pb = NSPasteboard.general
        switch c.op {
        case .copy: try await keys.tap(Hotkey("c", .command))
        case .cut: try await keys.tap(Hotkey("x", .command))
        case .paste: try await keys.tap(Hotkey("v", .command))
        case .pastePlain:
            guard let s = pb.string(forType: .string) else { throw AgentError("Clipboard không có chữ.") }
            try await keys.paste(s)
        case .set: pb.clearContents(); pb.setString(Self.expand(c.text), forType: .string)
        case .clear: pb.clearContents()
        }
    }

    private func app(_ a: AppAction) async throws {
        let label = a.name.isEmpty ? (a.bundleID.isEmpty ? a.path : a.bundleID) : a.name
        let byPath = a.path.isEmpty ? nil : URL(fileURLWithPath: (a.path as NSString).expandingTildeInPath)
        let running = NSWorkspace.shared.runningApplications.first {
            byPath != nil ? $0.bundleURL?.resolvingSymlinksInPath() == byPath!.resolvingSymlinksInPath() : AppCatalog.matches($0.bundleIdentifier, a.bundleID)
        }
        switch a.op {
        case .open:
            guard let url = byPath ?? AppCatalog.url(a.bundleID), url.pathExtension == "app",
                  FileManager.default.fileExists(atPath: url.path) else { throw AgentError("Không tìm thấy \(label) trên Mac.") }
            let c = NSWorkspace.OpenConfiguration()
            c.activates = true
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: c)
        case .activate:
            guard let running else { throw AgentError("\(label) chưa mở.") }
            try await activate(running)
        case .hide:
            guard let running else { throw AgentError("\(label) chưa mở.") }
            running.hide()
        case .quit: running?.terminate()
        case .forceQuit: running?.forceTerminate()
        }
    }

    private func system(_ s: SystemCommand) async throws {
        func volume(_ delta: Float, _ key: KeySender.Media) throws {
            guard let v = SystemAudio.volume else { return try keys.media(key) } // màn hình/DAC tự chỉnh âm lượng
            if delta > 0, SystemAudio.muted == true { SystemAudio.muted = false }
            SystemAudio.volume = v + delta
        }
        switch s {
        case .volumeUp: try volume(1 / 16, .volumeUp)
        case .volumeDown: try volume(-1 / 16, .volumeDown)
        case .mute: if let m = SystemAudio.muted { SystemAudio.muted = !m } else { try keys.media(.mute) }
        case .playPause: try keys.media(.play)
        case .nextTrack: try keys.media(.next)
        case .previousTrack: try keys.media(.previous)
        case .screenshotFull: try await keys.tap(Hotkey("3", [.command, .shift]))
        case .screenshotArea: try await keys.tap(Hotkey("4", [.command, .shift]))
        case .screenshotPanel: try await keys.tap(Hotkey("5", [.command, .shift]))
        case .lockScreen: try await keys.tap(Hotkey("q", [.command, .control]))
        case .displaySleep: _ = try await ProcessRunner.run("/usr/bin/pmset", ["displaysleepnow"])
        case .sleep: _ = try await ProcessRunner.run("/usr/bin/pmset", ["sleepnow"])
        case .emptyTrash:
            let r = try await ProcessRunner.run("/usr/bin/osascript", ["-e", "tell application \"Finder\" to empty trash"], timeout: 120)
            // -128: thùng rác đang trống nên Finder coi như bị huỷ.
            guard r.status == 0 || r.output.contains("-128") else { throw AgentError("Không dọn được Thùng rác: \(r.output.prefix(200))") }
        case .missionControl: try missionControl([])
        case .showDesktop: try missionControl(["1"])
        case .activityMonitor: try await app(AppAction(.open, bundleID: "com.apple.ActivityMonitor", name: "Activity Monitor"))
        case .finder: try await app(AppAction(.open, bundleID: "com.apple.finder", name: "Finder"))
        case .systemSettings: try await app(AppAction(.open, bundleID: "com.apple.systempreferences", name: "System Settings"))
        }
    }

    private func missionControl(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control")
        p.arguments = args
        try p.run()
    }

    private func script(_ kind: ScriptKind, _ source: String, _ context: ActionContext) async throws {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AgentError("Script đang trống.") }
        guard scriptsAllowed() else { throw AgentError("Chạy script đang tắt. Bật trong NN Deck trên Mac, mục Bảo mật.") }
        let print = Self.fingerprint(kind, source)
        if !isApproved(print) {
            context.waitingForApproval(true)
            switch await askApproval(kind, source) {
            case .always: remember(print)
            case .once: break
            case .deny: throw AgentError("Script bị từ chối trên Mac.")
            }
            try Task.checkCancellation()
        }
        let r = kind == .shell ? try await ProcessRunner.run("/bin/zsh", ["-c", source])
                               : try await ProcessRunner.run("/usr/bin/osascript", ["-e", source])
        guard r.status == 0 else { throw AgentError("Script lỗi (mã \(r.status)): \(r.output.prefix(300))") }
    }

    private func http(_ h: HTTPAction) async throws {
        guard let url = WebAction.normalize(h.url) else { throw AgentError("Địa chỉ HTTP không hợp lệ.") }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.httpMethod = h.method
        h.headers.forEach { r.setValue($1, forHTTPHeaderField: $0) }
        if !h.body.isEmpty, h.method != "GET" {
            r.httpBody = Data(Self.expand(h.body).utf8)
            if r.value(forHTTPHeaderField: "Content-Type") == nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        }
        let (_, resp) = try await URLSession.shared.data(for: r)
        if let code = (resp as? HTTPURLResponse)?.statusCode, code >= 400 { throw AgentError("Máy chủ trả về lỗi \(code).") }
    }
}

public enum ShortcutList {
    public static func names() async -> [String] {
        guard let r = try? await ProcessRunner.run("/usr/bin/shortcuts", ["list"], timeout: 10), r.status == 0 else { return [] }
        return r.output.split(separator: "\n").map(String.init).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
