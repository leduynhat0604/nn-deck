import CryptoKit
import NNDeckKit
import Foundation
import Network
import Observation

public struct PairingWindow: Equatable, Sendable {
    public var pin: String
    public var expires: Date
    public var attemptsLeft: Int
}

public struct LogEntry: Identifiable, Sendable {
    public let id = UUID()
    public let date = Date()
    public let text: String
    public let isError: Bool
}

/// Những việc máy chủ cần nhờ ứng dụng Mac làm.
@MainActor
public protocol AgentHost: AnyObject {
    var status: MacStatus { get }
    func listApps() async -> [AppInfo]
    func appIcon(path: String) async -> Data?
    func listShortcuts() async -> [String]
    func recordHotkey() async -> Hotkey?
    func stopRecording()
    func restartForUpdate()
}

/// Máy chủ WebSocket. Không lệnh nào được đọc trước khi thiết bị chứng minh nó giữ khoá ghép đôi.
@MainActor
@Observable
public final class AgentServer {
    public enum ListenState: Equatable { case stopped, starting, listening(UInt16), failed(String) }

    public private(set) var listenState: ListenState = .stopped
    public private(set) var pairing: PairingWindow?
    public private(set) var online: [String: UUID] = [:] // deviceID -> phiên
    public private(set) var log: [LogEntry] = []

    public let config: ConfigStore
    public let devices: DeviceStore
    public let runner: ActionRunner
    @ObservationIgnored private let performer: ActionPerforming
    @ObservationIgnored public weak var host: AgentHost?
    @ObservationIgnored public var addresses: () -> [String] = AgentServer.lanAddresses
    public let name: String
    private let version: String
    private let preferredPort: UInt16
    private let advertise: Bool

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let info = MacInfoReader()
    @ObservationIgnored private let menus = MenuReader()
    @ObservationIgnored public var brain = AssistantBrain()
    @ObservationIgnored private let screen = ClaudeScreen()
    @ObservationIgnored private var screenOwner: UUID?
    @ObservationIgnored private var sessions: [UUID: Session] = [:]
    @ObservationIgnored private var pairingTimer: Task<Void, Never>?
    @ObservationIgnored private var restart: Task<Void, Never>?
    @ObservationIgnored private var running = false

    static let pairingLifetime: TimeInterval = 180
    static let maxAttempts = 5
    static let maxUnauthenticated = 8

    public init(name: String, version: String, port: UInt16 = NNDeckInfo.defaultPort, advertise: Bool = true,
                config: ConfigStore, devices: DeviceStore, performer: ActionPerforming) {
        self.name = name; self.version = version; preferredPort = port; self.advertise = advertise
        self.config = config; self.devices = devices; self.performer = performer
        runner = ActionRunner(performer: performer)
        config.onChange = { [weak self] except in
            guard let self else { return }
            for s in self.sessions.values where s.authenticated && s.id != except { s.send(.config(self.config.config)) }
        }
    }

    public func note(_ s: String, error: Bool = false) {
        log.append(LogEntry(text: s, isError: error))
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }

    /// Các địa chỉ IPv4 của Mac trong mạng nội bộ.
    nonisolated public static func lanAddresses() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var out: [String] = []
        for i in sequence(first: first, next: { $0?.pointee.ifa_next }) {
            guard let a = i?.pointee, let sa = a.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  a.ifa_flags & UInt32(IFF_UP) != 0, a.ifa_flags & UInt32(IFF_LOOPBACK | IFF_POINTOPOINT) == 0 else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let s = String(cString: buf)
            if !s.hasPrefix("169.254."), !out.contains(s) { out.append(s) }
        }
        return out
    }

    // MARK: Lắng nghe

    public func start() {
        running = true
        listen(on: preferredPort, fallback: true)
    }

    public func stop() {
        running = false
        restart?.cancel()
        listener?.cancel()
        listener = nil
        sessions.values.forEach { $0.peer.close() }
        runner.cancelAll()
        listenState = .stopped
    }

    private func listen(on port: UInt16, fallback: Bool) {
        listenState = .starting
        let params = WebSocketPeer.parameters()
        params.allowLocalEndpointReuse = true
        params.includePeerToPeer = advertise // để iPhone nối thẳng khi không có router
        do {
            let l = try NWListener(using: params, on: port == 0 ? .any : NWEndpoint.Port(rawValue: port)!)
            if advertise {
                var txt = NWTXTRecord()
                txt["id"] = devices.serverID
                txt["v"] = "\(NNDeckInfo.protocolVersion)"
                l.service = NWListener.Service(name: name, type: NNDeckInfo.bonjourType, txtRecord: txt)
            }
            l.stateUpdateHandler = { [weak self, weak l] s in
                MainActor.assumeIsolated {
                    guard let self, let l, self.listener === l else { return }
                    switch s {
                    case .ready:
                        self.listenState = .listening(l.port?.rawValue ?? 0)
                        self.note("Đang lắng nghe ở cổng \(l.port?.rawValue ?? 0)")
                    case .failed(let e), .waiting(let e):
                        l.cancel()
                        self.listener = nil
                        if case .posix(.EADDRINUSE) = e, fallback {
                            self.note("Cổng \(port) đang bận, chuyển sang cổng khác", error: true)
                            return self.listen(on: 0, fallback: false)
                        }
                        self.listenState = .failed(WebSocketPeer.describeError(e))
                        self.note("Không mở được cổng: \(WebSocketPeer.describeError(e))", error: true)
                        self.scheduleRestart()
                    default: break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
            listener = l
            l.start(queue: .main)
        } catch {
            listenState = .failed(error.localizedDescription)
            scheduleRestart()
        }
    }

    private func scheduleRestart() {
        guard running else { return }
        restart?.cancel()
        restart = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled, let self, self.running, self.listener == nil { self.listen(on: self.preferredPort, fallback: true) }
        }
    }

    private func accept(_ c: NWConnection) {
        guard sessions.values.filter({ !$0.authenticated }).count < Self.maxUnauthenticated else { return c.cancel() }
        let s = Session(WebSocketPeer(c), server: self)
        sessions[s.id] = s
        s.start()
    }

    // MARK: Ghép đôi

    public func beginPairing() {
        let pin = String(format: "%06d", Int.random(in: 0..<1_000_000))
        pairing = PairingWindow(pin: pin, expires: Date().addingTimeInterval(Self.pairingLifetime), attemptsLeft: Self.maxAttempts)
        note("Đã tạo mã PIN mới")
        pairingTimer?.cancel()
        pairingTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.pairingLifetime))
            if !Task.isCancelled { self?.endPairing() }
        }
    }
    public func endPairing() { pairing = nil; pairingTimer?.cancel() }

    public func revoke(_ deviceID: String) {
        let n = devices.devices.first { $0.id == deviceID }?.name ?? deviceID
        devices.remove(deviceID)
        for s in sessions.values where s.deviceID == deviceID { s.peer.close("Thiết bị đã bị thu hồi quyền") }
        note("Đã thu hồi quyền của \(n)")
    }

    public func broadcastStatus() {
        guard let host else { return }
        for s in sessions.values where s.authenticated { s.send(.status(host.status)) }
    }

    fileprivate func consumeAttempt() -> String? {
        guard var w = pairing, w.expires > Date(), w.attemptsLeft > 0 else { return nil }
        w.attemptsLeft -= 1
        pairing = w
        return w.pin
    }

    fileprivate func pairingFailed() {
        note("Ghép đôi thất bại: sai mã PIN", error: true)
        if pairing?.attemptsLeft == 0 {
            endPairing()
            note("Nhập sai quá \(Self.maxAttempts) lần, đã đóng ghép đôi", error: true)
        }
    }

    fileprivate func pairingSucceeded(id: String, name: String, key: Data) throws {
        for s in sessions.values where s.deviceID == id && s.authenticated { s.peer.close("Đã ghép đôi lại") }
        try devices.add(id: id, name: name, key: key)
        endPairing()
        note("Đã ghép đôi với \(name)")
    }

    fileprivate func ended(_ s: Session) {
        sessions[s.id] = nil
        s.chats.forEach(brain.stop)
        if screenOwner == s.id { screenOwner = nil; screen.stop() }
        for h in s.held.values { performer.release(h) } // không để phím bị kẹt khi mất kết nối
        if let d = s.deviceID, online[d] == s.id {
            online[d] = nil
            note("\(devices.devices.first { $0.id == d }?.name ?? "Thiết bị") đã ngắt kết nối")
        }
    }

    fileprivate func authenticated(_ s: Session, model: String) {
        guard let d = s.deviceID else { return }
        for old in sessions.values where old !== s && old.deviceID == d && old.authenticated { old.peer.close("Có phiên mới hơn") }
        online[d] = s.id
        devices.seen(d, model: model)
        note("\(devices.devices.first { $0.id == d }?.name ?? "Thiết bị") đã kết nối")
        s.send(.welcome(Welcome(serverName: name, agentVersion: version, serverTime: Date().timeIntervalSince1970,
                                status: host?.status ?? MacStatus(), config: config.config,
                                view: devices.devices.first { $0.id == d }?.view, addresses: addresses())))
    }

    // MARK: Xử lý lệnh

    fileprivate func handle(_ m: ClientMessage, _ s: Session) {
        func attempt(_ body: () throws -> Void) {
            do { try body() } catch { note(error.localizedDescription, error: true); s.send(.notice(error.localizedDescription)) }
        }
        switch m {
        case .ready: break
        case .press(let p): press(p, s)
        case .test(let t):
            guard fresh(t.id, t.issuedAt, s) else { return }
            launch(id: t.id, steps: t.steps, stopOnError: t.stopOnError, profile: config.config.profile(t.profileID), confirmed: t.confirmed, s)
        case .cancel(let id): runner.cancel(id)
        case .cancelAll: runner.cancelAll()
        case .view(let v): if let d = s.deviceID { devices.setView(d, v) }
        case .saveProfile(let p):
            attempt {
                let r = try config.save(p, session: s.id)
                s.send(.saved(r))
                if !r.accepted { note("Profile “\(p.name)” đã đổi ở nơi khác, giữ cả hai bản") }
            }
        case .deleteProfile(let id, _): attempt { try config.delete(id) }
        case .reorderProfiles(let ids): attempt { try config.reorder(ids, session: s.id) }
        case .putAsset(let id, let data):
            attempt {
                guard AssetID.make(data) == id else { throw AgentError("Hình ảnh bị lỗi khi truyền.") }
                try config.putAsset(data)
                for o in sessions.values where o.authenticated && o !== s { o.send(.asset(id: id, data: data)) }
            }
        case .getAsset(let id): s.send(.asset(id: id, data: config.asset(id)))
        case .listApps: Task { if let h = host { s.send(.apps(await h.listApps())) } }
        case .appIcon(let path): Task { s.send(.appIcon(path: path, data: await host?.appIcon(path: path))) }
        case .listShortcuts: Task { if let h = host { s.send(.shortcuts(await h.listShortcuts())) } }
        case .recordHotkey: Task { s.send(.recorded(await host?.recordHotkey())) }
        case .stopRecording: host?.stopRecording()
        case .listBackups: s.send(.backups(config.backups()))
        case .makeBackup: attempt { try config.makeBackup(); s.send(.backups(config.backups())) }
        case .restoreBackup(let id):
            attempt {
                try config.restoreBackup(id)
                note("Đã khôi phục cấu hình từ bản sao lưu")
                s.send(.notice("Đã khôi phục cấu hình."))
                s.send(.backups(config.backups()))
            }
        case .pasteImage(let id, let data, let at):
            guard fresh(id, at, s) else { return }
            guard data.count <= NNDeckInfo.maxPhotoBytes else { return s.send(.run(RunStatus(id: id, state: .failed("Ảnh quá lớn.")))) }
            note("Nhận ảnh từ iPhone")
            Task {
                do { try await performer.pasteImage(data); s.send(.run(RunStatus(id: id, state: .done))) }
                catch { note(error.localizedDescription, error: true); s.send(.run(RunStatus(id: id, state: .failed(error.localizedDescription)))) }
            }
        case .readMenu: Task { s.send(.menu(await menus.read())) }
        case .pressMenu(let i, let app, let at):
            guard abs(Date().timeIntervalSince1970 - at) <= NNDeckInfo.pressLifetime else { return s.send(.menuPressed(i.id, problem: "Lệnh đến quá muộn nên đã bỏ qua.")) }
            Task { s.send(.menuPressed(i.id, problem: await menus.press(i, in: app))) }
        case .restartAgent: host?.restartForUpdate()
        case .brains: Task { s.send(.brains(await brain.status())) }
        case .chat(let r):
            s.chats.insert(r.id)
            brain.ask(r) { [weak s] e in s?.send(.chat(r.id, e)) }
        case .chatStop(let id): if s.chats.remove(id) != nil { brain.stop(id) }
        case .macInfo: Task { s.send(.macInfo(await info.read())) }
        case .screen(let c):
            // Mỗi lúc chỉ một iPhone xem; iPhone khác không điều khiển được phiên xem đó.
            if case .start = c { screenOwner = s.id } else if screenOwner != s.id { return }
            if c == .stop { screenOwner = nil }
            Task {
                await screen.handle(c, focus: { [performer] in try await performer.focus(bundleID: ClaudeScreen.bundleID) }) { [weak s] u in s?.send(.screen(u)) }
            }
        case .ping(let t): s.send(.pong(t, serverTime: Date().timeIntervalSince1970))
        }
    }

    /// Lệnh phải còn mới và chưa từng nhận.
    private func fresh(_ id: UUID, _ issuedAt: Double, _ s: Session) -> Bool {
        guard s.remember(id) else { return false }
        guard abs(Date().timeIntervalSince1970 - issuedAt) <= NNDeckInfo.pressLifetime else {
            note("Bỏ qua lệnh đã hết hạn", error: true)
            s.send(.run(RunStatus(id: id, state: .failed("Lệnh đã hết hạn do mạng chậm nên không được chạy."))))
            return false
        }
        return true
    }

    private func press(_ p: Press, _ s: Session) {
        if p.gesture == .up { // luôn chấp nhận, để phím không bị kẹt
            if let h = s.held.removeValue(forKey: p.buttonID) { performer.release(h) }
            else if s.pendingDown.contains(p.buttonID) { s.releasedEarly.insert(p.buttonID) } // nhấc tay trước khi phím kịp xuống
            return
        }
        guard fresh(p.id, p.issuedAt, s) else { return }
        // Chỉ chạy đúng nội dung nút đang lưu trên Mac.
        guard let profile = config.config.profile(p.profileID), let b = profile.button(p.buttonID) else {
            return s.send(.run(RunStatus(id: p.id, state: .failed("Nút không còn tồn tại trên Mac."))))
        }
        if b.needsConfirmation(longPress: p.gesture == .long), !p.confirmed {
            return s.send(.run(RunStatus(id: p.id, state: .failed("Nút này cần xác nhận trên iPhone."))))
        }
        if p.gesture == .down {
            guard let h = b.holdHotkey, s.held[b.id] == nil, s.pendingDown.insert(b.id).inserted else { return }
            Task {
                defer { s.pendingDown.remove(b.id); s.releasedEarly.remove(b.id) }
                do {
                    if profile.focusLinkedApp, let app = profile.linkedApp { try await performer.focus(bundleID: app) }
                    guard sessions[s.id] != nil else { return }
                    try performer.holdDown(h)
                    s.held[b.id] = h
                    s.send(.run(RunStatus(id: p.id, state: .done)))
                    if s.releasedEarly.contains(b.id), let h = s.held.removeValue(forKey: b.id) { performer.release(h) }
                } catch {
                    note("\(b.title): \(error.localizedDescription)", error: true)
                    s.send(.run(RunStatus(id: p.id, state: .failed(error.localizedDescription))))
                }
            }
            return
        }
        note("Nút “\(b.title.isEmpty ? "không tên" : b.title)” (\(profile.name))")
        launch(id: p.id, steps: p.gesture == .long ? b.longPress : b.actions, stopOnError: b.stopOnError,
               profile: profile, confirmed: p.confirmed, s)
    }

    private func launch(id: UUID, steps: [ActionStep], stopOnError: Bool, profile: Profile?, confirmed: Bool, _ s: Session) {
        let context = ActionContext(
            confirmed: confirmed,
            waitingForApproval: { [weak s] waiting in if waiting { s?.send(.run(RunStatus(id: id, state: .waitingApproval))) } },
            navigate: { [weak s] n in s?.send(.navigate(n)) })
        let app = profile?.focusLinkedApp == true ? profile?.linkedApp : nil
        runner.start(id: id, steps: steps, stopOnError: stopOnError, focusApp: app, context: context) { [weak self, weak s] state in
            s?.send(.run(RunStatus(id: id, state: state)))
            if case .failed(let m) = state { self?.note(m, error: true) }
        }
    }
}

extension WebSocketPeer {
    static func describeError(_ e: NWError) -> String {
        if case .posix(.EPERM) = e { return "macOS không cho mở cổng (EPERM). NN Deck đang bị chạy trong sandbox." }
        if case .posix(.EADDRINUSE) = e { return "Cổng đang được ứng dụng khác dùng" }
        return e.localizedDescription
    }
}

// MARK: - Phiên của một iPhone

@MainActor
private final class Session {
    var chats = Set<UUID>()
    enum Phase {
        case fresh
        case pairOffered(sid: Data, deviceID: String, deviceName: String)
        case pairReplied(sid: Data, deviceID: String, deviceName: String, isk: Data, clientShare: Data, serverShare: Data)
        case keyed
        case open
    }

    let id = UUID()
    let peer: WebSocketPeer
    unowned let server: AgentServer
    var phase = Phase.fresh
    var deviceID: String?
    var held: [UUID: Hotkey] = [:]
    var pendingDown: Set<UUID> = []
    var releasedEarly: Set<UUID> = []
    private var channel: SecureChannel?
    private var recent: [UUID] = []

    var authenticated: Bool { if case .open = phase { return true } else { return false } }

    init(_ peer: WebSocketPeer, server: AgentServer) { self.peer = peer; self.server = server }

    func start() {
        // Máy chủ giữ phiên qua từ điển `sessions`, nên callback chỉ giữ tham chiếu yếu.
        peer.onEvent = { [weak self] e in
            guard let self else { return }
            switch e {
            case .ready: break
            case .message(let d): self.receive(d)
            case .closed: self.server.ended(self)
            }
        }
        peer.start()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if let self, !self.authenticated { self.peer.close("Hết thời gian xác thực") }
        }
    }

    func remember(_ id: UUID) -> Bool {
        guard !recent.contains(id) else { return false }
        recent.append(id)
        if recent.count > 300 { recent.removeFirst(100) }
        return true
    }

    func send(_ m: ServerMessage) {
        guard authenticated, let d = try? Wire.encode(m), let sealed = try? channel?.seal(d) else { return }
        peer.send(sealed)
    }

    private func reply(_ h: Handshake) { if let d = try? Wire.encode(h) { peer.send(d) } }

    private func refuse(_ r: Refusal) {
        guard let d = try? Wire.encode(Handshake.refused(r)) else { return peer.close() }
        peer.send(d) { [weak self] in
            Task { try? await Task.sleep(for: .milliseconds(200)); self?.peer.close() }
        }
    }

    private func receive(_ data: Data) {
        switch phase {
        case .open, .keyed:
            guard let plain = try? channel?.open(data) else {
                server.note("Từ chối dữ liệu không xác thực được", error: true)
                return peer.close()
            }
            let msg = try? Wire.decode(ClientMessage.self, plain)
            if case .keyed = phase {
                // Gói đầu tiên giải mã được chính là bằng chứng thiết bị giữ đúng khoá.
                guard case .ready(let model, _, let view)? = msg else { return peer.close() }
                phase = .open
                if let view, let deviceID { server.devices.setView(deviceID, view) }
                server.authenticated(self, model: model)
            } else if let msg {
                server.handle(msg, self)
            }
        default:
            guard data.count < 4096, let h = try? Wire.decode(Handshake.self, data) else { return peer.close() }
            handshake(h)
        }
    }

    private func handshake(_ h: Handshake) {
        do {
            switch (phase, h) {
            case (.fresh, .pairStart(let v, let nonce, let id, let name)):
                guard v == NNDeckInfo.protocolVersion else { return refuse(.versionMismatch) }
                guard server.pairing != nil else { return refuse(.pairingClosed) }
                guard nonce.count == 16, id.count <= 64, name.count <= 100 else { return peer.close() }
                let mine = Data.random(16)
                phase = .pairOffered(sid: PairingBinding.sessionID(client: nonce, server: mine), deviceID: id, deviceName: name)
                reply(.pairChallenge(nonce: mine, serverID: server.devices.serverID, serverName: server.name))

            case (.pairOffered(let sid, let id, let name), .pairShare(let share)):
                // Trừ lượt ngay khi trả lời, vì từ đây phía bên kia đã kiểm tra được một PIN.
                guard let pin = server.consumeAttempt() else { return refuse(.pairingClosed) }
                let pace = try CPace(pin: pin, context: PairingBinding.context, sid: sid)
                let isk = try pace.sessionKey(
                    peerShare: share, initiator: (share, PairingBinding.initiator(id: id, name: name)),
                    responder: (pace.share, PairingBinding.responder(id: server.devices.serverID, name: server.name)))
                phase = .pairReplied(sid: sid, deviceID: id, deviceName: name, isk: isk, clientShare: share, serverShare: pace.share)
                reply(.pairReply(pace.share))

            case (.pairReplied(let sid, let id, let name, let isk, let clientShare, let serverShare), .pairConfirm(let tag)):
                guard CPace.verify(tag: tag, isk: isk, sid: sid, share: clientShare, ad: PairingBinding.initiator(id: id, name: name)) else {
                    server.pairingFailed()
                    return refuse(.wrongPIN)
                }
                try server.pairingSucceeded(id: id, name: name, key: CPace.deviceKey(isk: isk, sid: sid))
                reply(.pairDone(CPace.confirmationTag(isk: isk, sid: sid, share: serverShare,
                                                      ad: PairingBinding.responder(id: server.devices.serverID, name: server.name))))

            case (.fresh, .sessionStart(let v, let id, let ephemeral, let nonce)):
                guard v == NNDeckInfo.protocolVersion else { return refuse(.versionMismatch) }
                guard let key = server.devices.key(id) else { return refuse(.unknownDevice) }
                let mine = Curve25519.KeyAgreement.PrivateKey(), myNonce = Data.random(16)
                let t = SessionBinding.transcript(deviceID: id, clientKey: ephemeral, clientNonce: nonce,
                                                  serverKey: mine.publicKey.rawRepresentation, serverNonce: myNonce)
                channel = try SecureChannel(deviceKey: key, ephemeral: mine, peer: ephemeral, transcript: t, isClient: false)
                deviceID = id
                phase = .keyed
                reply(.sessionAccept(ephemeral: mine.publicKey.rawRepresentation, nonce: myNonce))

            default: peer.close()
            }
        } catch {
            server.note("Lỗi bắt tay: \(error.localizedDescription)", error: true)
            peer.close()
        }
    }
}
