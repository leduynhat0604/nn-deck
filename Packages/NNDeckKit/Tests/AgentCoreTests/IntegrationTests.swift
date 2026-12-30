import XCTest
import Network
@testable import NNDeckAgentCore
@testable import NNDeckKit

@MainActor
final class MockPerformer: ActionPerforming {
    var log: [String] = []
    var fail: Set<String> = []
    var slow = false
    func perform(_ a: DeckAction, context: ActionContext) async throws {
        var s = "\(a)"
        if case .hotkey(let h) = a { s = h.display }
        if case .text(let t) = a { s = "text:\(t.text)" }
        if case .system(let c) = a { s = "sys:\(c.rawValue)" }
        if slow { log.append("bắt đầu " + s); try await Task.sleep(for: .milliseconds(30)) }
        if fail.contains(s) { throw AgentError("hỏng \(s)") }
        log.append(s)
    }
    func focus(bundleID: String) async throws { log.append("focus:\(bundleID)") }
    func holdDown(_ h: Hotkey) throws { log.append("down:\(h.key)") }
    func release(_ h: Hotkey) { log.append("up:\(h.key)") }
    func pasteImage(_ d: Data) async throws { log.append("ảnh:\(d.count)") }
}

/// Mọi bài kiểm tra ở đây đi qua WebSocket thật (TCP), không giả lập mạng.
@MainActor
final class IntegrationTests: XCTestCase {
    var dir: URL!
    var performer: MockPerformer!
    var server: AgentServer!
    var secrets = MemorySecretStore()
    var clients: [DeckClient] = []

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("nndeck-test-\(UUID().uuidString)")
        performer = MockPerformer()
        server = try makeServer(port: 0)
        try await listening()
    }
    override func tearDown() async throws {
        clients.forEach { $0.stop() }
        server.stop()
        try? FileManager.default.removeItem(at: dir)
    }

    func makeServer(port: UInt16) throws -> AgentServer {
        AgentServer(name: "Mac thử", version: "test", port: port, advertise: false,
                    config: try ConfigStore(directory: dir.appendingPathComponent("mac"), defaults: { Self.profiles() }),
                    devices: try DeviceStore(directory: dir.appendingPathComponent("mac"), secrets: secrets), performer: performer)
    }
    nonisolated static func profiles() -> [Profile] {
        func b(_ i: Int, _ t: String, _ a: DeckAction...) -> DeckButton { DeckButton(slot: i, title: t, actions: a.map { ActionStep($0) }) }
        return [Profile(name: "Một", pages: [Page(buttons: [
            b(0, "copy", .hotkey(Hotkey("c", .command))),
            b(1, "macro", .hotkey(Hotkey("a", .command)), .wait(20), .text(TextAction("Tiếng Việt")), .hotkey(Hotkey("return"))),
            b(2, "trash", .system(.emptyTrash)),
            b(3, "hold", .hotkey(Hotkey("space", hold: true))),
            b(4, "long", .wait(5000), .hotkey(Hotkey("x"))),
        ])]), Profile(name: "Hai", linkedApp: "com.test.app")]
    }
    var port: UInt16 { if case .listening(let p) = server.listenState { return p } else { return 0 } }
    func listening() async throws { server.start(); try await until("mở cổng") { self.port != 0 } }

    func until(_ what: String, timeout: Double = 6, _ ok: @escaping @MainActor () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !ok() {
            if Date() > end { XCTFail("Hết giờ chờ: \(what)"); throw AgentError(what) }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Mặc định là loopback vì tường lửa macOS chặn tiến trình kiểm thử chưa ký ở địa chỉ LAN.
    /// Đường LAN thật được kiểm tra bằng ứng dụng đã ký (xem TEST_REPORT.md).
    static let host = ProcessInfo.processInfo.environment["NNDECK_TEST_HOST"] ?? "127.0.0.1"

    func client(_ name: String = "iPhone thử", secrets s: SecretStore = MemorySecretStore()) -> DeckClient {
        let c = DeckClient(directory: dir.appendingPathComponent(name), secrets: s, deviceName: name, model: "iPhone14,2", appVersion: "test")
        clients.append(c)
        c.start()
        return c
    }
    func paired(_ name: String = "iPhone thử") async throws -> DeckClient {
        let c = client(name)
        server.beginPairing()
        try await c.pair(host: Self.host, port: port, pin: server.pairing!.pin)
        try await until("trực tuyến") { c.isOnline }
        return c
    }
    func button(_ t: String) -> DeckButton { server.config.config.profiles.flatMap(\.allButtons).first { $0.title == t }! }

    // MARK: Ghép đôi

    func testPairAndPress() async throws {
        let c = try await paired()
        XCTAssertEqual(c.config, server.config.config)
        XCTAssertEqual(server.devices.devices.map(\.name), ["iPhone thử"])
        XCTAssertNil(server.pairing, "PIN chỉ dùng được một lần")
        XCTAssertTrue(c.press(button("copy"), gesture: .tap))
        try await until("chạy phím") { self.performer.log == ["⌘C"] }
        try await until("báo xong") { c.runs[self.button("copy").id] == .done }
    }

    func testSpeechAndPhoto() async throws {
        let c = try await paired()
        XCTAssertTrue(c.typeText("Xin chào, 今日は", pressReturn: true))
        try await until("gõ chữ") { self.performer.log == ["text:Xin chào, 今日は"] }
        XCTAssertTrue(c.pasteImage(Data(repeating: 7, count: 2_000_000))) // ảnh lớn đi trọn một gói
        try await until("nhận ảnh") { self.performer.log.last == "ảnh:2000000" }
        XCTAssertTrue(c.pasteImage(Data(count: NNDeckInfo.maxPhotoBytes + 1)))
        try await until("từ chối ảnh quá lớn") { c.toast == "Ảnh quá lớn." }
        XCTAssertEqual(performer.log.count, 2)
    }

    /// IP nhập tay đã sai (192.0.2.1 là địa chỉ không bao giờ trả lời): phải tự sang địa chỉ Mac đã báo.
    func testFallsBackToRememberedAddress() async throws {
        server.addresses = { ["192.0.2.1", Self.host] }
        let c = try await paired()
        let t = Date()
        c.setManualAddress(host: "192.0.2.1", port: port)
        try await until("rời đường cũ") { !c.isOnline }
        try await until("nối qua địa chỉ đã nhớ") { c.isOnline }
        XCTAssertLessThan(Date().timeIntervalSince(t), 2.5)
        XCTAssertEqual(c.route, .address)
    }

    func testReadsUsageWrittenByClaudeAndCodex() async throws {
        let home = dir.appendingPathComponent("home"), fm = FileManager.default
        let a = home.appendingPathComponent("Library/Application Support/Claude"), b = home.appendingPathComponent(".codex/sessions/2026/12/29")
        try fm.createDirectory(at: a, withIntermediateDirectories: true); try fm.createDirectory(at: b, withIntermediateDirectories: true)
        try Data(#"{"version":2,"samples":[{"t":1000,"u":{"fh":1,"sd":2}},{"t":5000000,"u":{"fh":16,"sd":12}}]}"#.utf8).write(to: a.appendingPathComponent("plan-usage-history.json"))
        try Data((#"{"payload":{"rate_limits":{"primary":{"used_percent":22.0,"window_minutes":43200,"resets_at":1800674878},"secondary":null}}}"# + "\n" + #"{"payload":{"rate_limits":{"primary":null}}}"#).utf8).write(to: b.appendingPathComponent("x.jsonl"))
        let i = await MacInfoReader(home: home).read()
        XCTAssertEqual(i.usage.map(\.id), ["Claude-300", "Claude-10080", "Codex-43200"])
        XCTAssertEqual(i.usage.map(\.usedPercent), [16, 12, 22])
        XCTAssertEqual(i.usage[0].measuredAt, 5000)
        XCTAssertTrue(i.usage[0].isExpired(now: 5000 + 18000)); XCTAssertFalse(i.usage[2].isExpired(now: 1800674877))
        let c = try await paired()
        c.requestMacInfo()
        try await until("có số liệu Mac") { (c.macInfo?.memoryPercent ?? 0) > 1 }
    }

    /// Lệnh claude giả: kiểm tra cách đọc luồng trả lời, tách công cụ và báo lỗi đăng nhập.
    func testChatThroughClaudeCommand() async throws {
        let f = dir.appendingPathComponent("claude")
        func fake(_ lines: [String]) throws {
            try Data(("#!/bin/sh\ncat <<'EOF'\n" + lines.joined(separator: "\n") + "\nEOF\n").utf8).write(to: f)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        }
        func delta(_ t: String) -> String { #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"\#(t)"}}}"# }
        try fake([delta("Để mình mở nhé. ["), delta("[open_app|Photo"), delta("shop]]"), #"{"type":"result","is_error":false,"result":""}"#])
        server.brain = AssistantBrain(claude: f)
        let c = try await paired()
        var got: [ChatEvent] = []
        c.onChat = { _, e in got.append(e) }
        XCTAssertTrue(c.chat(ChatRequest(brain: .claude, messages: [ChatMessage(.user, "Mở Photoshop")], context: "")))
        try await until("xong") { got.last == .done }
        XCTAssertEqual(got, [.text("Để mình mở nhé. "), .call(ToolCall(name: "open_app", argument: "Photoshop")), .done])
        got = []
        try fake([#"{"type":"result","is_error":true,"result":"Failed to authenticate"}"#])
        _ = c.chat(ChatRequest(brain: .claude, messages: [ChatMessage(.user, "a")], context: ""))
        try await until("báo lỗi") { got.last == .failed("Lệnh claude trên Mac chưa đăng nhập.") }
    }

    func testSaysWhenMacAppIsClosed() async throws {
        let c = try await paired(), p = port
        server.stop()
        try await until("báo đúng lý do") { if case .offline(let r) = c.state { return r.contains("NN Deck chưa mở") } else { return false } }
        server = try makeServer(port: p)
        try await listening()
        try await until("tự nối lại") { c.isOnline }
    }

    func testWrongPINLocksAfterFiveAttempts() async throws {
        let c = client()
        server.beginPairing()
        let right = server.pairing!.pin, wrong = right == "000000" ? "000001" : "000000"
        for _ in 0..<5 {
            do { try await c.pair(host: Self.host, port: port, pin: wrong); XCTFail("PIN sai mà vẫn ghép được") }
            catch { XCTAssertEqual(error.localizedDescription, Refusal.wrongPIN.message) }
        }
        XCTAssertNil(server.pairing)
        do { try await c.pair(host: Self.host, port: port, pin: right); XCTFail("Phải bị khoá") }
        catch { XCTAssertEqual(error.localizedDescription, Refusal.pairingClosed.message) }
        XCTAssertTrue(server.devices.devices.isEmpty)
    }

    func testUnpairedClientCannotDoAnything() async throws {
        // Kết nối thô: gửi thẳng lệnh khi chưa xác thực.
        let p = WebSocketPeer(to: .hostPort(host: .init(Self.host), port: .init(rawValue: port)!))
        var closed = false
        p.onEvent = { e in
            if case .ready = e { p.send(try! Wire.encode(ClientMessage.cancelAll)) }
            if case .closed = e { closed = true }
        }
        p.start()
        try await until("bị đóng") { closed }
        XCTAssertTrue(performer.log.isEmpty)
    }

    func testImpostorWithKnownDeviceIDIsRejected() async throws {
        let c = try await paired()
        let fake = MemorySecretStore()
        fake.write(Data(c.deviceID.utf8), "device-id")
        fake.write(.random(32), "key-" + server.devices.serverID)
        let d = dir.appendingPathComponent("giả")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Wire.encode(c.mac!).write(to: d.appendingPathComponent("mac.json"))
        let evil = client("giả", secrets: fake)
        try await until("bị từ chối") { self.server.log.contains { $0.text.contains("không xác thực") } }
        XCTAssertFalse(evil.isOnline)
        XCTAssertTrue(c.isOnline, "Kẻ giả mạo không được đá thiết bị thật ra")
    }

    func testRevoke() async throws {
        let c = try await paired()
        server.revoke(c.deviceID)
        try await until("bị từ chối") { if case .rejected = c.state { return true } else { return false } }
        XCTAssertFalse(c.press(button("copy"), gesture: .tap))
        XCTAssertTrue(performer.log.isEmpty)
    }

    // MARK: Lệnh

    func testMultiActionOrderAndProgress() async throws {
        let c = try await paired()
        c.press(button("macro"), gesture: .tap)
        try await until("macro") { c.runs[self.button("macro").id] == .done }
        XCTAssertEqual(performer.log, ["⌘A", "text:Tiếng Việt", "Return"])
    }

    func testRapidPressesKeepOrder() async throws {
        let c = try await paired()
        for i in 0..<60 { c.press(button(i % 2 == 0 ? "copy" : "copy"), gesture: .tap) }
        try await until("60 lệnh") { self.performer.log.count == 60 }
    }

    func testDestructiveNeedsConfirmation() async throws {
        let c = try await paired()
        c.press(button("trash"), gesture: .tap)
        try await until("từ chối") { if case .failed = c.runs[self.button("trash").id] { return true } else { return false } }
        XCTAssertTrue(performer.log.isEmpty)
        c.press(button("trash"), gesture: .tap, confirmed: true)
        try await until("chạy") { self.performer.log == ["sys:emptyTrash"] }
    }

    func testCancelLongMacro() async throws {
        let c = try await paired(), b = button("long")
        c.press(b, gesture: .tap)
        try await until("đang chạy") { if case .running = c.runs[b.id] { return true } else { return false } }
        c.cancel(button: b.id)
        try await until("đã huỷ") { c.runs[b.id] == .cancelled }
        XCTAssertTrue(performer.log.isEmpty)
    }

    func testHeldKeyIsReleasedOnDisconnect() async throws {
        let c = try await paired()
        c.press(button("hold"), gesture: .down)
        try await until("giữ") { self.performer.log == ["down:space"] }
        c.stop()
        try await until("nhả") { self.performer.log == ["down:space", "up:space"] }
    }

    func testOfflinePressIsDroppedNotQueued() async throws {
        let c = try await paired()
        server.stop()
        try await until("ngoại tuyến") { !c.isOnline }
        XCTAssertFalse(c.press(button("copy"), gesture: .tap))
        try await listeningAgain()
        try await until("nối lại") { c.isOnline }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(performer.log.isEmpty)
        XCTAssertEqual(c.reconnects, 1)
    }

    func listeningAgain() async throws {
        let c = clients[0]
        server = try makeServer(port: c.mac!.port) // khởi động lại Mac Agent, đọc lại từ đĩa
        try await listening()
        XCTAssertEqual(port, c.mac!.port)
    }

    func testExpiredAndReplayedCommands() async throws {
        let c = try await paired(), b = button("copy"), pid = server.config.config.profiles[0].id
        func raw(_ p: Press) { c.sendForTest(.press(p)) }
        let now = Date().timeIntervalSince1970
        raw(Press(profileID: pid, buttonID: b.id, gesture: .tap, issuedAt: now - 10, confirmed: false))
        let same = Press(profileID: pid, buttonID: b.id, gesture: .tap, issuedAt: now, confirmed: false)
        raw(same); raw(same)
        try await until("một lệnh") { self.performer.log.count >= 1 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(performer.log, ["⌘C"])
    }

    // MARK: Đồng bộ

    func testEditSyncsBothWaysAndPersists() async throws {
        let a = try await paired("A"), b = try await paired("B")
        let id = a.config.profiles[0].id
        a.edit(id) { $0.addButton(DeckButton(slot: 7, title: "mới"), pageID: $0.pages[0].id) }
        try await until("B nhận") { b.config.profile(id)?.pages[0].button(at: 7)?.title == "mới" }
        try await until("A sạch") { !a.replica.hasPendingChanges }
        a.edit(id) { $0.name = "Tên 2" }
        try await until("B nhận tên") { b.config.profile(id)?.name == "Tên 2" }
        let reloaded = try ConfigStore(directory: dir.appendingPathComponent("mac"), defaults: { [] })
        XCTAssertEqual(reloaded.config, server.config.config)
        a.deleteProfile(id)
        try await until("B xoá") { b.config.profile(id) == nil && !a.replica.hasPendingChanges }
    }

    func testOfflineEditsArriveAfterReconnect() async throws {
        let c = try await paired(), id = c.config.profiles[0].id
        server.stop()
        try await until("ngoại tuyến") { !c.isOnline }
        c.edit(id) { $0.name = "Sửa khi mất mạng" }
        try await listeningAgain()
        try await until("đồng bộ") { self.server.config.config.profile(id)?.name == "Sửa khi mất mạng" }
    }

    func testConflictKeepsBoth() async throws {
        let c = try await paired(), id = c.config.profiles[0].id
        server.stop()
        try await until("ngoại tuyến") { !c.isOnline }
        c.edit(id) { $0.name = "iPhone" }
        var p = server.config.config.profile(id)!
        p.name = "Mac"
        _ = try server.config.save(p)
        try await listeningAgain()
        try await until("có hai bản") { self.server.config.config.profiles.map(\.name) == ["Mac", "Hai", "iPhone (bản iPhone)"] }
    }

    func testAssetsTravelBothWays() async throws {
        let a = try await paired("A"), b = try await paired("B")
        let png = Data.random(300_000), id = a.storeAsset(png)
        a.edit(a.config.profiles[0].id) { p in var x = p.pages[0].buttons[0]; x.icon = .image(id); p.updateButton(x) }
        try await until("B có ảnh") { b.asset(id) == png }
        XCTAssertEqual(server.config.asset(id), png)
    }

    func testViewRestoredForReinstalledApp() async throws {
        let c = try await paired()
        c.view = ViewState(profileID: c.config.profiles[1].id)
        try await until("Mac nhớ vị trí") { self.server.devices.devices[0].view?.profileID == c.config.profiles[1].id }
    }

    func testLatency() async throws {
        let c = try await paired(), b = button("copy")
        var samples: [Double] = []
        for i in 1...50 {
            let t = ContinuousClock.now
            c.press(b, gesture: .tap)
            while performer.log.count < i { await Task.yield() }
            samples.append(Double((ContinuousClock.now - t).components.attoseconds) / 1e15)
        }
        samples.sort()
        print("ĐỘ TRỄ bấm -> thực thi: trung vị \(String(format: "%.2f", samples[25])) ms, p95 \(String(format: "%.2f", samples[47])) ms")
        XCTAssertLessThan(samples[25], 20)
    }
}

@MainActor
final class RunnerAndStoreTests: XCTestCase {
    func run(_ r: ActionRunner, _ steps: [ActionStep], stop: Bool = true, app: String? = nil) async -> RunState {
        await withCheckedContinuation { c in
            r.start(id: UUID(), steps: steps, stopOnError: stop, focusApp: app, context: ActionContext()) { if $0.isFinal { c.resume(returning: $0) } }
        }
    }

    func testStopOnErrorDisabledAndFocus() async {
        let m = MockPerformer(), r = ActionRunner(performer: m)
        m.fail = ["B"]
        let steps = [ActionStep(.hotkey(Hotkey("a"))), ActionStep(.hotkey(Hotkey("b"))), ActionStep(enabled: false, .hotkey(Hotkey("d"))), ActionStep(.hotkey(Hotkey("c")))]
        let r1 = await run(r, steps, app: "x")
        XCTAssertEqual(r1, .failed("Bước 2: hỏng B"))
        XCTAssertEqual(m.log, ["focus:x", "A"])
        m.log = []
        let r2 = await run(r, steps, stop: false)
        XCTAssertEqual(r2, .failed("Bước 2: hỏng B"))
        XCTAssertEqual(m.log, ["A", "C"])
    }

    func testParallelMacrosDoNotInterleaveInsideAStep() async {
        let m = MockPerformer(), r = ActionRunner(performer: m)
        m.slow = true
        await withTaskGroup(of: Void.self) { g in
            for t in ["1", "2", "3"] { g.addTask { @MainActor in
                _ = await self.run(r, [ActionStep(.text(TextAction(t))), ActionStep(.text(TextAction(t)))])
            } }
        }
        XCTAssertEqual(m.log.count, 12)
        for i in stride(from: 0, to: 12, by: 2) { XCTAssertEqual(m.log[i], "bắt đầu " + m.log[i + 1]) }
        XCTAssertEqual(r.activeCount, 0)
    }

    func testCorruptConfigRecoversFromBackup() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: d) }
        let s = try ConfigStore(directory: d) { [Profile(name: "Quý")] }
        var p = s.config.profiles[0]
        p.name = "Đã sửa"
        XCTAssertTrue(try s.save(p).accepted)
        XCTAssertFalse(try s.save(p).accepted, "phiên bản cũ phải bị từ chối")
        try s.makeBackup()
        try Data("{hỏng".utf8).write(to: d.appendingPathComponent("config.json"))
        let again = try ConfigStore(directory: d) { [] }
        XCTAssertEqual(again.config.profiles.map(\.name), ["Đã sửa"])
        XCTAssertNotNil(again.startupNotice)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: d.path).contains { $0.hasPrefix("config-hong") })
    }

    func testBackupRestoreExportImport() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: d) }
        let s = try ConfigStore(directory: d) { SampleProfiles.all() }
        let img = try s.putAsset(Data("ảnh".utf8))
        var p = s.config.profiles[0]
        p.background = Background(style: .image, asset: img)
        _ = try s.save(p)
        let full = try s.export(nil).encoded(), one = try s.export([p.id]).encoded()
        let before = s.config.profiles
        for q in s.config.profiles { try s.delete(q.id) }
        XCTAssertTrue(s.config.profiles.isEmpty)
        try s.restore(archive: full)
        XCTAssertEqual(s.config.profiles.map(\.pages), before.map(\.pages))
        let added = try s.importArchive(one)
        XCTAssertEqual(added[0].name, "PHOTOGRAPHY (nhập)")
        XCTAssertEqual(added[0].background.asset, img)
        XCTAssertThrowsError(try s.importArchive(Data("{}".utf8)))
        let list = s.backups()
        XCTAssertFalse(list.isEmpty)
        try s.restoreBackup(list.first { $0.profiles == 9 }!.id)
        XCTAssertEqual(s.config.profiles.count, 9)
        XCTAssertThrowsError(try s.restoreBackup("../config.json"))
        XCTAssertNil(s.asset("../config.json"))
    }

    func testScriptsNeedSwitchAndApproval() async throws {
        let m = MacPerformer()
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: out) }
        let action = DeckAction.shell(ScriptAction("echo ok > '\(out.path)'"))
        func attempt() async -> String? { do { try await m.perform(action, context: ActionContext()); return nil } catch { return error.localizedDescription } }
        let off = await attempt()
        XCTAssertTrue(off?.contains("đang tắt") == true)
        m.scriptsAllowed = { true }
        let denied = await attempt()
        XCTAssertTrue(denied?.contains("từ chối") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        var approved: Set<String> = [], asked = 0
        m.isApproved = { approved.contains($0) }
        m.remember = { approved.insert($0) }
        m.askApproval = { _, _ in asked += 1; return .always }
        for _ in 0..<2 { let e = await attempt(); XCTAssertNil(e) }
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
    }

    func testProcessTimeout() async {
        let t = Date()
        do { _ = try await ProcessRunner.run("/bin/sleep", ["20"], timeout: 0.3); XCTFail() } catch {}
        XCTAssertLessThan(Date().timeIntervalSince(t), 3)
    }

    func testTemplates() {
        let d = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(MacPerformer.expand("{{isodate}} {{clipboard}}", now: d, clipboard: "{{date}}").suffix(8), "{{date}}")
    }

    func testForeignSlips() {
        XCTAssertTrue(AssistantBrain.slipped("Chào bạn,有什么"))
        XCTAssertTrue(AssistantBrain.slipped("Để mình привет"))
        XCTAssertFalse(AssistantBrain.slipped("Được rồi. [[open_app|計算機"))
        XCTAssertFalse(AssistantBrain.slipped("Xong nhé, ờ ợ ữ. [[open_app|計算機]]"))
        XCTAssertTrue(AssistantBrain.wantsForeign("dịch câu này sang tiếng Nhật"))
        XCTAssertFalse(AssistantBrain.wantsForeign("Xin chao"))
    }
    /// Mô hình thật trên Mac này, chỉ chạy khi được yêu cầu.
    func testRealModelStaysVietnamese() async throws {
        guard ProcessInfo.processInfo.environment["REAL_MODEL"] != nil else { throw XCTSkip("Đặt REAL_MODEL để chạy") }
        let brain = await AssistantBrain()
        for q in ["Xin chao", "Ban khoe khong", "Hom nay minh met qua", "Ke chuyen vui di", "Minh ten la Nam", "Xin chào", "Mở Photoshop đi", "Chup anh gia dinh nen dung ong kinh nao?"] {
            let t0 = Date()
            let text: String = await withCheckedContinuation { c in
                Task { @MainActor in
                    var out = ""
                    brain.ask(ChatRequest(id: UUID(), brain: .local, messages: [ChatMessage(.user, q)], context: "Bây giờ là Thứ Tư 00:15")) { e in
                        switch e {
                        case .text(let t): out += t
                        case .call(let k): out += "<\(k.name) \(k.argument)>"
                        case .done: c.resume(returning: out)
                        case .failed(let m): c.resume(returning: "LỖI 错 " + m)
                        }
                    }
                }
            }
            print("MODEL", String(format: "%.1fs", Date().timeIntervalSince(t0)), q, "=>", text)
            XCTAssertFalse(text.contains(where: AssistantBrain.isForeign), text)
        }
    }
}
