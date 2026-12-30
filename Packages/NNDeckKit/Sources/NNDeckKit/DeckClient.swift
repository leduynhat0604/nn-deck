import CryptoKit
import Foundation
import Network
import Observation

public struct PairedMac: Codable, Equatable, Sendable {
    public var serverID: String
    public var name: String
    public var host: String?
    public var port: UInt16
    /// Người dùng đã nhập IP thủ công: luôn thử địa chỉ này trước.
    public var manual: Bool
    public var hosts: [String]?
}

public struct DiscoveredMac: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let endpoint: NWEndpoint
    /// Chỉ thấy qua kết nối trực tiếp, không qua router.
    public var direct = false
}

public enum LinkState: Equatable, Sendable {
    case unpaired, connecting, online
    case offline(String)
    case rejected(String)
}

/// Toàn bộ logic phía iPhone: tìm Mac, ghép đôi, kết nối, tự nối lại, đồng bộ cấu hình và gửi lệnh.
@MainActor
@Observable
public final class DeckClient {
    // Trạng thái hiển thị
    public private(set) var state: LinkState = .unpaired
    public private(set) var mac: PairedMac?
    public private(set) var discovered: [DiscoveredMac] = []
    public private(set) var macStatus = MacStatus()
    public private(set) var agentVersion = ""
    public private(set) var replica = ConfigReplica()
    public private(set) var runs: [UUID: RunState] = [:]      // theo mã nút (hoặc mã lần chạy thử)
    public private(set) var latencyMs: [Double] = []
    public private(set) var reconnects = 0
    public private(set) var events: [String] = []
    public private(set) var apps: [AppInfo] = []
    public private(set) var appIcons: [String: Data] = [:]
    public private(set) var shortcuts: [String] = []
    public private(set) var backups: [BackupInfo] = []
    public private(set) var recording = false
    public private(set) var macInfo: MacInfo?
    public private(set) var brains: [BrainStatus] = []
    public private(set) var menu: AppMenu?
    public private(set) var menuLoaded = false
    public private(set) var screenFrame: Data?
    public private(set) var screenProblem: String?
    public private(set) var assetsRevision = 0
    public private(set) var browserDenied = false
    /// Đường đang dùng, và kết quả lần thử gần nhất của từng đường.
    public private(set) var route: RouteKind?
    public private(set) var routeResults: [RouteKind: String] = [:]
    public private(set) var hasNetwork = true
    public var view = ViewState() { didSet { if view != oldValue { viewChanged() } } }
    public var toast: String?

    @ObservationIgnored public var onNavigate: ((Navigation) -> Void)?
    @ObservationIgnored public var onRunFinished: ((Bool) -> Void)?
    @ObservationIgnored public var onChat: ((UUID, ChatEvent) -> Void)?
    @ObservationIgnored private var waiters: [UUID: (RunState) -> Void] = [:]
    @ObservationIgnored public var onFrontApp: ((String) -> Void)?
    @ObservationIgnored private var nearby: [DiscoveredMac] = []
    @ObservationIgnored private var nearbyDirect: [DiscoveredMac] = []
    @ObservationIgnored private var directBrowser: NWBrowser?
    @ObservationIgnored private var race: UUID?
    @ObservationIgnored private var racers: [ObjectIdentifier: WebSocketPeer] = [:]
    @ObservationIgnored private var raceSaw: Set<Bool> = []
    @ObservationIgnored private var badRoutes: Set<String> = []
    @ObservationIgnored private var iconsAsked: Set<String> = []
    @ObservationIgnored private var onRecorded: ((Hotkey?) -> Void)?

    public var config: DeckConfig { replica.config }
    public var isOnline: Bool { state == .online }

    // Nội bộ
    private let directory: URL
    private let secrets: SecretStore
    public let deviceID: String
    public let deviceName: String
    private let model: String
    private let appVersion: String
    @ObservationIgnored private var peer: WebSocketPeer?
    @ObservationIgnored private var channel: SecureChannel?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private var active = false
    @ObservationIgnored private var clockOffset: Double = 0
    @ObservationIgnored private var bestRTT = Double.infinity
    @ObservationIgnored private var lastHeard = Date()
    @ObservationIgnored private var inFlight: [UUID: Profile] = [:]
    @ObservationIgnored private var runOwner: [UUID: UUID] = [:]
    @ObservationIgnored private var requestedAssets: Set<String> = []
    @ObservationIgnored private var everConnected = false

    public init(directory: URL, secrets: SecretStore, deviceName: String, model: String, appVersion: String) {
        self.directory = directory
        self.secrets = secrets
        self.deviceName = String(deviceName.prefix(60))
        self.model = model
        self.appVersion = appVersion
        try? FileManager.default.createDirectory(at: directory.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: directory.appendingPathComponent("icons"), withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: directory.appendingPathComponent("apps.json")), let a = try? Wire.decode([AppInfo].self, d) { apps = a }
        if let d = secrets.read("device-id"), let s = String(data: d, encoding: .utf8) {
            deviceID = s
        } else {
            deviceID = UUID().uuidString
            try? secrets.write(Data(deviceID.utf8), "device-id")
        }
        if let d = try? Data(contentsOf: directory.appendingPathComponent("replica.json")),
           let r = try? Wire.decode(ConfigReplica.self, d) { replica = r }
        if let d = try? Data(contentsOf: directory.appendingPathComponent("mac.json")),
           let m = try? Wire.decode(PairedMac.self, d), secrets.read("key-" + m.serverID) != nil {
            mac = m
            if let h = m.host, !m.manual, !WebSocketPeer.isReusable(h) { mac?.host = nil } // địa chỉ cáp do bản cũ lưu
            state = .offline("Chưa kết nối")
        }
        if let old = try? String(contentsOf: directory.appendingPathComponent("events.log"), encoding: .utf8) {
            events = old.split(separator: "\n").suffix(120).map(String.init) + ["--- mở app ---"]
        }
        if let d = try? Data(contentsOf: directory.appendingPathComponent("view.json")),
           let v = try? Wire.decode(ViewState.self, d) { view = v }
        view = view.validated(in: config)
    }

    // MARK: Vòng đời

    /// Gọi khi ứng dụng lên nền trước.
    public func start() {
        guard !active else { return }
        active = true
        startBrowser()
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            MainActor.assumeIsolated {
                guard let self, self.active else { return }
                self.hasNetwork = path.status == .satisfied
                self.log("Mạng: \(path.status) qua \(path.availableInterfaces.map(\.name).joined(separator: ","))")
                guard path.status == .satisfied, self.peer == nil else { return }
                self.cancelRace()
                self.attempt = 0
                self.connectNow()
            }
        }
        m.start(queue: .main)
        monitor = m
        attempt = 0
        connectNow()
        if mac == nil { startDirectBrowser() } // ghép đôi lần đầu cũng không cần router
    }

    /// Gọi khi ứng dụng xuống nền: đóng kết nối chủ động để không lệnh nào bị gửi muộn.
    public func stop() {
        active = false
        retry?.cancel()
        browser?.cancel(); browser = nil
        stopDirectBrowser()
        cancelRace()
        monitor?.cancel(); monitor = nil
        persistNow()
        if let p = peer { p.close("Ứng dụng đã xuống nền") }
    }

    private func startBrowser() {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: NNDeckInfo.bonjourType, domain: nil), using: .tcp)
        b.stateUpdateHandler = { [weak self] s in
            MainActor.assumeIsolated {
                guard let self else { return }
                if case .waiting(let e) = s { self.browserDenied = true; self.log("Chưa tìm được Mac: \(WebSocketPeer.describe(e))") }
                if case .ready = s { self.browserDenied = false }
                if case .failed(let e) = s {
                    self.log("Tìm Mac lỗi: \(WebSocketPeer.describe(e))")
                    self.browser?.cancel()
                    self.browser = nil
                    Task { try? await Task.sleep(for: .seconds(2)); if self.active, self.browser == nil { self.startBrowser() } }
                }
            }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.log("Bonjour: " + results.map { "\($0.endpoint) [\($0.interfaces.map(\.name).joined(separator: ","))]" }.joined(separator: "; "))
                self.nearby = Self.macs(results, direct: false)
                self.foundMacs()
            }
        }
        b.start(queue: .main)
        browser = b
    }

    private static func macs(_ results: Set<NWBrowser.Result>, direct: Bool) -> [DiscoveredMac] {
        results.compactMap { r in
            guard case .service(let name, _, _, _) = r.endpoint else { return nil }
            var id = name
            if case .bonjour(let txt) = r.metadata, let v = txt["id"] { id = v }
            return DiscoveredMac(id: id, name: name, endpoint: r.endpoint, direct: direct)
        }
    }

    private func foundMacs() {
        let extra = nearbyDirect.filter { d in !nearby.contains { $0.id == d.id } }
        discovered = (nearby + extra).sorted { $0.name < $1.name }
        guard active, peer == nil, let id = mac?.serverID else { return }
        let seen = Set((nearby + nearbyDirect).filter { $0.id == id }.map(\.direct))
        guard !seen.subtracting(raceSaw).isEmpty else { return } // chỉ chạy lại khi có đường mới
        cancelRace()
        attempt = 0
        connectNow()
    }

    /// Tìm Mac không qua router. Chỉ bật khi chưa nối được, vì việc dò này làm Wi-Fi chậm đi.
    private func startDirectBrowser() {
        guard active, directBrowser == nil, !isOnline else { return }
        let p = NWParameters.tcp
        p.includePeerToPeer = true
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: NNDeckInfo.bonjourType, domain: nil), using: p)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.nearbyDirect = Self.macs(results, direct: true)
                self.foundMacs()
            }
        }
        b.start(queue: .main)
        directBrowser = b
        log("Bắt đầu tìm Mac trực tiếp, không qua router")
    }
    private func stopDirectBrowser() { directBrowser?.cancel(); directBrowser = nil; nearbyDirect = [] }

    public func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        events.append("\(f.string(from: Date()))  \(s)")
        if events.count > 200 { events.removeFirst(events.count - 200) }
        try? Data(events.joined(separator: "\n").utf8).write(to: directory.appendingPathComponent("events.log"))
    }

    // MARK: Kết nối

    public func reconnect() {
        cancelRace()
        badRoutes = []
        if let p = peer { p.close("Kết nối lại theo yêu cầu") }
        attempt = 0
        connectNow()
    }

    /// Mọi đường có thể tới Mac. Được thử gần như cùng lúc; đường nào thông trước thì dùng.
    private func routes(_ m: PairedMac) -> [Route] {
        var list: [Route] = []
        func add(_ host: String, _ delay: Double) {
            guard WebSocketPeer.isReusable(host) || m.manual, let port = NWEndpoint.Port(rawValue: m.port) else { return }
            let e = NWEndpoint.hostPort(host: .init(host), port: port)
            if !list.contains(where: { $0.kind == .address && $0.endpoint == e }) { list.append(Route(kind: .address, endpoint: e, delay: delay)) }
        }
        if m.manual, let h = m.host { add(h, 0) }
        if let d = nearby.first(where: { $0.id == m.serverID }) { list.append(Route(kind: .wifi, endpoint: d.endpoint, delay: m.manual ? 0.3 : 0)) }
        if let h = m.host { add(h, 0.3) }
        for (i, h) in (m.hosts ?? []).enumerated() { add(h, 0.4 + 0.1 * Double(i)) }
        #if os(iOS) && !targetEnvironment(simulator)
        if let d = nearbyDirect.first(where: { $0.id == m.serverID }) { list.append(Route(kind: .direct, endpoint: d.endpoint, delay: 0.8)) }
        if let d = nearby.first(where: { $0.id == m.serverID }) { list.append(Route(kind: .cable, endpoint: d.endpoint, delay: 1.2)) }
        #endif
        if let only = ProcessInfo.processInfo.environment["NNDECK_ONLY_ROUTE"] { list.removeAll { $0.kind.rawValue != only } } // để thử riêng một đường
        let good = list.filter { !badRoutes.contains($0.key) }
        if good.isEmpty { badRoutes = [] }
        return good.isEmpty ? list : good
    }

    private func connectNow() {
        retry?.cancel()
        guard active, peer == nil, race == nil, let m = mac, let key = secrets.read("key-" + m.serverID) else { return }
        if case .rejected = state { return }
        let list = routes(m)
        raceSaw = Set((nearby + nearbyDirect).filter { $0.id == m.serverID }.map(\.direct))
        var results: [RouteKind: String] = [:]
        for k in RouteKind.allCases where !list.contains(where: { $0.kind == k }) { results[k] = "Không thấy Mac" }
        routeResults = results
        guard !list.isEmpty else { return raceFailed() }
        if attempt == 0 { state = .connecting }

        let id = UUID()
        race = id
        racers = [:]
        var waiting = list.count
        for r in list {
            Task { [weak self] in
                if r.delay > 0 { try? await Task.sleep(for: .seconds(r.delay)) }
                guard let self, self.race == id else { return }
                self.log("Thử \(r.kind.title): \(r.endpoint)")
                let p = WebSocketPeer(to: r.endpoint, using: r.parameters())
                self.racers[ObjectIdentifier(p)] = p
                p.onEvent = { [weak self, weak p] event in
                    guard let self, let p, self.race == id else { return }
                    switch event {
                    case .ready: self.won(p, r, key: key)
                    case .closed(let reason):
                        self.racers[ObjectIdentifier(p)] = nil
                        self.routeResults[r.kind] = reason
                        self.log("\(r.kind.title) không được: \(reason)")
                        waiting -= 1
                        if waiting == 0 { self.race = nil; self.raceFailed() }
                    case .message: break
                    }
                }
                p.start()
                try? await Task.sleep(for: .seconds(5))
                if self.race == id, self.racers[ObjectIdentifier(p)] != nil { p.close("Mac không phản hồi") }
            }
        }
    }

    private func cancelRace() {
        race = nil
        let old = racers.values
        racers = [:]
        old.forEach { $0.close() }
    }

    /// Đường đầu tiên thông: bỏ các đường còn lại và bắt tay.
    private func won(_ p: WebSocketPeer, _ r: Route, key: Data) {
        racers[ObjectIdentifier(p)] = nil
        cancelRace()
        peer = p
        let eph = Curve25519.KeyAgreement.PrivateKey(), nonce = Data.random(16)
        p.onEvent = { [weak self, weak p] event in
            guard let self, let p, self.peer === p else { return }
            switch event {
            case .ready: break
            case .message(let data):
                if self.channel != nil { return self.receive(data) }
                self.finishHandshake(data, p, key: key, eph: eph, nonce: nonce)
            case .closed(let reason):
                // Thông mạng nhưng không bắt tay được, ví dụ IP cũ nay là máy khác: lần sau thử đường khác trước.
                if !self.isOnline { self.badRoutes.insert(r.key); self.routeResults[r.kind] = reason }
                self.disconnected(reason)
            }
        }
        route = p.actualKind(r.kind)
        sendHandshake(.sessionStart(version: NNDeckInfo.protocolVersion, deviceID: deviceID,
                                    ephemeral: eph.publicKey.rawRepresentation, nonce: nonce), p)
        Task { [weak self, weak p] in // bắt tay không xong trong 6 giây thì bỏ
            try? await Task.sleep(for: .seconds(6))
            guard let self, let p, self.peer === p, !self.isOnline else { return }
            p.close("Mac không phản hồi")
        }
    }

    private func raceFailed() {
        guard mac != nil else { return }
        state = .offline(offlineReason)
        if attempt >= 1 { startDirectBrowser() }
        scheduleRetry()
    }

    /// Lý do dễ hiểu nhất từ kết quả của mọi đường.
    private var offlineReason: String {
        let name = mac?.name ?? "Mac"
        if browserDenied { return "iPhone chưa cho NN Deck dùng Mạng cục bộ. Mở Cài đặt, chọn NN Deck để bật." }
        if !hasNetwork { return "iPhone chưa có mạng. Bật Wi-Fi hoặc cắm cáp vào Mac." }
        if routeResults.values.contains(WebSocketPeer.refused) { return "\(name) đang bật nhưng NN Deck chưa mở. Hãy mở NN Deck trên Mac." }
        return "Không thấy \(name). Kiểm tra Mac đang thức và NN Deck đang mở, hoặc cắm cáp USB."
    }

    private func sendHandshake(_ h: Handshake, _ p: WebSocketPeer) {
        if let d = try? Wire.encode(h) { p.send(d) }
    }

    private func finishHandshake(_ data: Data, _ p: WebSocketPeer, key: Data, eph: Curve25519.KeyAgreement.PrivateKey, nonce: Data) {
        guard let h = try? Wire.decode(Handshake.self, data) else { return p.close("Phản hồi không hợp lệ") }
        switch h {
        case .sessionAccept(let serverKey, let serverNonce):
            let t = SessionBinding.transcript(deviceID: deviceID, clientKey: eph.publicKey.rawRepresentation, clientNonce: nonce,
                                              serverKey: serverKey, serverNonce: serverNonce)
            guard let c = try? SecureChannel(deviceKey: key, ephemeral: eph, peer: serverKey, transcript: t, isClient: true) else {
                return p.close("Khoá phiên không hợp lệ")
            }
            channel = c
            send(.ready(model: model, appVersion: appVersion, view: config.profiles.isEmpty ? nil : view))
        case .refused(let r):
            // Lời từ chối chưa được xác thực nên không tự xoá khoá; chỉ dừng và để người dùng quyết định.
            log("Mac từ chối: \(r.message)")
            if r == .unknownDevice || r == .versionMismatch { state = .rejected(r.message) }
            p.close(r.message)
        default: p.close("Phản hồi không hợp lệ")
        }
    }

    private func disconnected(_ reason: String) {
        peer = nil
        route = nil
        channel = nil
        heartbeat?.cancel()
        inFlight = [:]
        requestedAssets = []
        runOwner = [:]
        runs = runs.filter { $0.value.isFinal }
        if recording { recording = false; onRecorded?(nil); onRecorded = nil }
        log("\(isOnline ? "Mất kết nối" : "Không nối được"): \(reason)")
        if case .rejected = state { return }
        guard mac != nil else { state = .unpaired; return }
        state = .offline(reason)
        scheduleRetry()
    }

    private func scheduleRetry() {
        guard active, mac != nil else { return }
        let delay = [0.2, 0.5, 1, 2, 3][min(attempt, 4)]
        attempt += 1
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { self?.connectNow() }
        }
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        lastHeard = Date()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isOnline else { return }
                if Date().timeIntervalSince(self.lastHeard) > 5 {
                    self.peer?.close("Mất tín hiệu từ Mac")
                    return
                }
                self.send(.ping(Date().timeIntervalSince1970))
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    // MARK: Ghép đôi

    public func pair(with target: DiscoveredMac, pin: String) async throws { try await pair(target.endpoint, pin: pin, manual: nil, direct: target.direct) }

    public func pair(host: String, port: UInt16, pin: String) async throws {
        guard let p = NWEndpoint.Port(rawValue: port), !host.isEmpty else { throw PairingError("Địa chỉ không hợp lệ.") }
        try await pair(.hostPort(host: .init(host), port: p), pin: pin, manual: (host, port))
    }

    private func pair(_ endpoint: NWEndpoint, pin: String, manual: (String, UInt16)?, direct: Bool = false) async throws {
        cancelRace()
        let params = WebSocketPeer.parameters()
        params.includePeerToPeer = direct
        let p = WebSocketPeer(to: endpoint, using: params)
        let stream = AsyncStream<WebSocketPeer.Event> { c in
            p.onEvent = { e in
                c.yield(e)
                if case .closed = e { c.finish() }
            }
        }
        defer { p.close() }
        p.start()
        let timeout = Task { try? await Task.sleep(for: .seconds(10)); if !Task.isCancelled { p.close("Mac không phản hồi") } }
        defer { timeout.cancel() }

        var it = stream.makeAsyncIterator()
        func next() async throws -> Handshake {
            while let e = await it.next() {
                switch e {
                case .message(let d):
                    let h = try Wire.decode(Handshake.self, d)
                    if case .refused(let r) = h { throw PairingError(r.message) }
                    return h
                case .closed(let reason): throw PairingError(reason)
                case .ready: continue
                }
            }
            throw PairingError("Mất kết nối khi ghép đôi.")
        }
        let first = await it.next()
        guard case .ready? = first else {
            var why = ""
            if case .closed(let r)? = first { why = " (\(r))" }
            throw PairingError("Không kết nối được tới Mac\(why). Kiểm tra hai máy cùng mạng Wi-Fi.")
        }

        let nonce = Data.random(16)
        sendHandshake(.pairStart(version: NNDeckInfo.protocolVersion, nonce: nonce, deviceID: deviceID, deviceName: deviceName), p)
        guard case .pairChallenge(let serverNonce, let serverID, let serverName) = try await next() else { throw PairingError("Phản hồi không hợp lệ.") }
        let sid = PairingBinding.sessionID(client: nonce, server: serverNonce)
        let pace = try CPace(pin: pin, context: PairingBinding.context, sid: sid)
        sendHandshake(.pairShare(pace.share), p)
        guard case .pairReply(let serverShare) = try await next() else { throw PairingError("Phản hồi không hợp lệ.") }
        let me = (pace.share, PairingBinding.initiator(id: deviceID, name: deviceName))
        let them = (serverShare, PairingBinding.responder(id: serverID, name: serverName))
        let isk = try pace.sessionKey(peerShare: serverShare, initiator: me, responder: them)
        sendHandshake(.pairConfirm(CPace.confirmationTag(isk: isk, sid: sid, share: me.0, ad: me.1)), p)
        guard case .pairDone(let tag) = try await next(),
              CPace.verify(tag: tag, isk: isk, sid: sid, share: them.0, ad: them.1) else {
            throw PairingError("Không xác thực được Mac. Hãy thử lại với mã PIN mới.")
        }
        try secrets.write(CPace.deviceKey(isk: isk, sid: sid), "key-" + serverID)

        if mac?.serverID != serverID { // Mac khác: bắt đầu với cấu hình của Mac đó
            replica = ConfigReplica()
            view = ViewState()
        }
        let addr = manual ?? p.remoteAddress.map { ($0.host, $0.port) }
        mac = PairedMac(serverID: serverID, name: serverName, host: addr.flatMap { manual != nil || WebSocketPeer.isReusable($0.0) ? $0.0 : nil }, port: addr?.1 ?? NNDeckInfo.defaultPort, manual: manual != nil)
        persistMac()
        log("Đã ghép đôi với \(serverName)")
        state = .connecting
        attempt = 0
        cancelRace()
        peer?.close()
        peer = nil
        connectNow()
    }

    public func setManualAddress(host: String?, port: UInt16) {
        guard mac != nil else { return }
        let h = host?.trimmingCharacters(in: .whitespaces) ?? ""
        mac!.manual = !h.isEmpty
        if !h.isEmpty { mac!.host = h; mac!.port = port }
        persistMac()
        reconnect()
    }

    /// Quên Mac này. Cấu hình vẫn nằm trên Mac.
    public func forget() {
        if let m = mac { secrets.delete("key-" + m.serverID) }
        mac = nil
        state = .unpaired
        retry?.cancel()
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("mac.json"))
        cancelRace()
        peer?.close("Đã quên Mac")
        state = .unpaired
    }

    // MARK: Nhận tin

    private func receive(_ data: Data) {
        guard let plain = try? channel?.open(data) else { peer?.close("Không giải mã được dữ liệu"); return }
        lastHeard = Date()
        guard let msg = try? Wire.decode(ServerMessage.self, plain) else { return } // tin của phiên bản mới hơn
        switch msg {
        case .welcome(let w):
            clockOffset = w.serverTime - Date().timeIntervalSince1970
            bestRTT = .infinity
            macStatus = w.status
            log("Quyền Accessibility trên Mac: \(w.status.accessibility ? "đã có" : "chưa có")")
            agentVersion = w.agentVersion
            let fresh = config.profiles.isEmpty
            replica.merge(w.config)
            view = (fresh ? w.view ?? view : view).validated(in: config)
            if everConnected { reconnects += 1 }
            everConnected = true
            attempt = 0
            state = .online
            badRoutes = []
            stopDirectBrowser()
            if let r = route { routeResults[r] = "Đang dùng" }
            if let addr = peer?.remoteAddress, var m = mac {
                if !m.manual { m.port = addr.port; if WebSocketPeer.isReusable(addr.host) { m.host = addr.host } }
                if let a = w.addresses, !a.isEmpty { m.hosts = a }
                m.name = w.serverName
                mac = m
                persistMac()
            }
            log("Đã kết nối \(w.serverName) qua \(route?.title ?? "?") (\(peer?.remoteAddress?.host ?? "?"))")
            persistSoon()
            startHeartbeat()
            fetchMissingAssets()
            importInbox()
            pushPending()
            if let f = w.status.frontApp { onFrontApp?(f) }
        case .config(let c):
            replica.merge(c)
            view = view.validated(in: config)
            persistSoon()
            fetchMissingAssets()
        case .saved(let r):
            guard let sent = inFlight.removeValue(forKey: r.profileID) else { return }
            for id in r.missingAssets { if let d = asset(id) { send(.putAsset(id: id, data: d)) } }
            if let copy = replica.acknowledge(r, sent: sent) {
                toast = "Profile đã bị đổi trên Mac. Bản của iPhone được giữ thành “\(copy)”."
                fetchMissingAssets()
            }
            view = view.validated(in: config)
            persistSoon()
            pushPending()
        case .run(let s):
            let owner = runOwner[s.id] ?? s.id
            runs[owner] = s.state
            if s.state.isFinal {
                runOwner[s.id] = nil
                waiters.removeValue(forKey: owner)?(s.state)
                if case .failed(let m) = s.state { toast = m; log("Lỗi: \(m)"); onRunFinished?(false) }
                if case .done = s.state { onRunFinished?(true) }
                clearLater(owner, s.state)
            }
        case .navigate(let n): onNavigate?(n)
        case .status(let s):
            let front = s.frontApp != macStatus.frontApp ? s.frontApp : nil
            if s.accessibility != macStatus.accessibility { log("Quyền Accessibility trên Mac: \(s.accessibility ? "đã có" : "chưa có")") }
            macStatus = s
            if let front { onFrontApp?(front) }
        case .asset(let id, let d):
            requestedAssets.remove(id)
            if let d, AssetID.make(d) == id { storeAsset(d) }
        case .apps(let a):
            if a.map(\.path) != apps.map(\.path) { try? Wire.encode(a).write(to: directory.appendingPathComponent("apps.json")) }
            apps = a
        case .appIcon(let path, let d):
            iconsAsked.insert(path)
            guard appIcons[path] != d ?? Data() else { return }
            appIcons[path] = d ?? Data()
            if let d { try? d.write(to: iconFile(path)) }
        case .shortcuts(let s): shortcuts = s
        case .recorded(let h):
            recording = false
            onRecorded?(h)
            onRecorded = nil
        case .backups(let b): backups = b
        case .macInfo(let i): macInfo = i
        case .brains(let b): brains = b
        case .chat(let id, let e): onChat?(id, e)
        case .menu(let m): menu = m; menuLoaded = true
        case .menuPressed(_, let problem): if let problem { toast = problem; requestMenu() }
        case .screen(let u):
            switch u {
            case .frame(let d): screenFrame = d; screenProblem = nil; send(.screen(.received))
            case .unavailable(let why): screenFrame = nil; screenProblem = why
            }
        case .notice(let s): toast = s; log(s)
        case .pong(let t, let serverTime):
            let now = Date().timeIntervalSince1970, rtt = now - t
            latencyMs.append(rtt * 1000)
            if latencyMs.count > 60 { latencyMs.removeFirst() }
            if rtt <= bestRTT * 1.5 { clockOffset = serverTime - (now - rtt / 2); bestRTT = min(bestRTT, rtt) }
        }
    }

    private func clearLater(_ owner: UUID, _ state: RunState) {
        var seconds = 0.7
        if case .failed = state { seconds = 2.5 }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if self?.runs[owner] == state { self?.runs[owner] = nil }
        }
    }

    fileprivate func send(_ m: ClientMessage) {
        guard let p = peer, channel != nil, let d = try? Wire.encode(m), let sealed = try? channel!.seal(d) else { return }
        p.send(sealed)
    }

    // MARK: Lệnh

    private var serverNow: Double { Date().timeIntervalSince1970 + clockOffset }

    /// Gửi lệnh bấm nút. Khi ngoại tuyến, lệnh bị bỏ hẳn chứ không xếp hàng để chạy sau.
    @discardableResult
    public func press(_ button: DeckButton, gesture: Gesture, confirmed: Bool = false, in owner: UUID? = nil) -> Bool {
        guard isOnline, let profileID = owner ?? view.profileID else {
            if gesture != .up { toast = "Đang ngoại tuyến. Lệnh không được gửi." }
            return false
        }
        let p = Press(profileID: profileID, buttonID: button.id, gesture: gesture, issuedAt: serverNow, confirmed: confirmed)
        if gesture != .up {
            // Nút vừa sửa phải tới Mac trước lệnh bấm.
            pushPending()
            runOwner[p.id] = button.id
        }
        send(.press(p))
        return true
    }

    public func test(_ button: DeckButton, profileID: UUID, confirmed: Bool) -> Bool {
        guard isOnline else { toast = "Đang ngoại tuyến. Không chạy thử được."; return false }
        let t = TestRun(profileID: profileID, steps: button.activeActions, stopOnError: button.stopOnError, issuedAt: serverNow, confirmed: confirmed)
        runOwner[t.id] = button.id
        send(.test(t))
        return true
    }

    /// Gõ chữ vào ứng dụng đang ở phía trước. Chữ nhiều dòng thì dán, vì gõ phím Return giữa chừng sẽ gửi tin nhắn dở.
    @discardableResult
    public func typeText(_ text: String, pressReturn: Bool, into app: String? = nil) -> Bool {
        guard let p = anyProfile else { return false }
        let a = TextAction(text, method: text.contains("\n") ? .paste : .type, pressReturn: pressReturn)
        return test(DeckButton(title: "Nói", actions: (app.map { [ActionStep(.app(AppAction(.open, bundleID: $0, name: "Claude"))), ActionStep(.wait(250))] } ?? []) + [ActionStep(.text(a))]), profileID: p, confirmed: false)
    }

    @discardableResult
    public func pasteImage(_ data: Data) -> Bool {
        guard isOnline else { toast = "Đang ngoại tuyến. Ảnh chưa được gửi."; return false }
        send(.pasteImage(id: UUID(), data: data, issuedAt: serverNow))
        return true
    }

    /// Lệnh chạy ngay không được kéo ứng dụng gắn với profile lên trước, nên ưu tiên profile không gắn ứng dụng.
    private var anyProfile: UUID? {
        (config.profiles.first { $0.linkedApp == nil || !$0.focusLinkedApp } ?? config.profiles.first)?.id
    }

    public func cancel(button id: UUID) { for (run, owner) in runOwner where owner == id { send(.cancel(run)) } }
    public func cancelAll() { send(.cancelAll) }
    public func requestApps() { send(.listApps) }

    /// Ứng dụng đang mở trên Mac, thứ tự cố định theo tên để vị trí không nhảy khi chuyển qua lại.
    public var runningApps: [AppInfo] { apps.filter { $0.running && $0.inDock != false } }
    public func isFront(_ a: AppInfo) -> Bool { a.front ?? (a.bundleID == macStatus.frontApp) }

    @discardableResult
    public func switchTo(_ a: AppInfo) -> Bool {
        let step = ActionStep(.app(AppAction(.open, bundleID: a.bundleID, path: a.path, name: a.name)))
        guard let p = anyProfile else { return false }
        return test(DeckButton(title: a.name, actions: [step]), profileID: p, confirmed: false)
    }
    /// Logo lấy từ bộ nhớ của iPhone trước để hiện ngay cả khi ngoại tuyến, rồi hỏi Mac một lần mỗi phiên để cập nhật.
    public func requestIcon(_ path: String) {
        if appIcons[path] == nil, let d = try? Data(contentsOf: iconFile(path)) { appIcons[path] = d }
        guard isOnline, iconsAsked.insert(path).inserted else { return }
        send(.appIcon(path: path))
    }
    private func iconFile(_ path: String) -> URL {
        directory.appendingPathComponent("icons/" + SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined() + ".png")
    }
    /// Ứng dụng khớp với một nút mở app; Adobe thêm số phiên bản vào bundle ID nên lấy bản dùng gần nhất.
    public func installed(_ a: AppAction) -> AppInfo? {
        if !a.path.isEmpty, let x = apps.first(where: { $0.path == a.path }) { return x }
        let w = a.bundleID.lowercased()
        guard !w.isEmpty else { return nil }
        return apps.filter { let id = $0.bundleID.lowercased(); return id == w || id.hasPrefix(w + ".") }.max { ($0.lastUsed ?? 0) < ($1.lastUsed ?? 0) }
    }
    /// Chỉ khởi động lại ứng dụng NN Deck sang bản mới, không đụng tới Mac.
    public func restartAgent() { send(.restartAgent) }
    public func requestBrains() { send(.brains) }
    public func chat(_ r: ChatRequest) -> Bool { guard isOnline else { return false }; send(.chat(r)); return true }
    public func stopChat(_ id: UUID) { send(.chatStop(id)) }

    /// Chạy một nút và chờ kết quả thật từ Mac. Trả về nil khi thành công, ngược lại là lý do.
    public func perform(_ b: DeckButton, in owner: UUID? = nil, confirmed: Bool = false) async -> String? {
        guard isOnline else { return "Mac đang ngoại tuyến" }
        return await withCheckedContinuation { c in
            var done = false
            @MainActor func finish(_ s: String?) { if !done { done = true; waiters[b.id] = nil; c.resume(returning: s) } }
            waiters[b.id] = { s in
                switch s {
                case .done: finish(nil)
                case .failed(let m): finish(m)
                default: finish("Lệnh đã bị huỷ")
                }
            }
            let sent = if let owner { press(b, gesture: .tap, confirmed: confirmed, in: owner) } else { anyProfile.map { test(b, profileID: $0, confirmed: confirmed) } ?? false }
            if !sent { finish("Không gửi được lệnh") }
            Task { try? await Task.sleep(for: .seconds(12)); finish("Mac không báo kết quả") }
        }
    }

    /// Mọi ứng dụng cài trên Mac, hay dùng gần đây xếp trước.
    public var frequentApps: [AppInfo] {
        let recent = Date().timeIntervalSince1970 - 30 * 86400
        return apps.filter { ($0.uses ?? 0) > 0 && ($0.lastUsed ?? 0) > recent && $0.bundleID != "com.duynhat.decklink.agent" }
            .sorted { ($0.uses ?? 0, $0.lastUsed ?? 0) > ($1.uses ?? 0, $1.lastUsed ?? 0) }
    }
    public func requestMenu() { menuLoaded = false; send(.readMenu) }
    public func pressMenu(_ i: MenuItem, in app: String) {
        guard isOnline else { toast = "Đang ngoại tuyến. Lệnh không được gửi."; return }
        send(.pressMenu(i, app: app, issuedAt: serverNow))
    }
    public func requestMacInfo() { send(.macInfo) }
    public func screen(_ c: ScreenCommand) {
        if c == .stop { screenFrame = nil; screenProblem = nil }
        send(.screen(c))
    }
    public func requestShortcuts() { send(.listShortcuts) }
    public func requestBackups() { send(.listBackups) }
    public func makeBackup() { send(.makeBackup) }
    public func restoreBackup(_ id: String) { send(.restoreBackup(id)) }

    public func recordHotkey(_ done: @escaping (Hotkey?) -> Void) {
        guard isOnline else { toast = "Cần kết nối Mac để ghi phím."; return done(nil) }
        recording = true
        onRecorded = done
        send(.recordHotkey)
    }
    public func stopRecording() { recording = false; onRecorded = nil; send(.stopRecording) }

    // MARK: Sửa cấu hình

    public func update(_ profile: Profile) {
        guard config.profile(profile.id) != profile else { return }
        replica.upsert(profile)
        changed()
    }
    public func edit(_ id: UUID, _ body: (inout Profile) -> Void) {
        guard var p = config.profile(id) else { return }
        body(&p)
        update(p)
    }
    public func deleteProfile(_ id: UUID) { replica.delete(id); changed() }
    public func reorderProfiles(_ ids: [UUID]) { replica.reorder(ids); changed() }

    private func changed() {
        view = view.validated(in: config)
        persistSoon()
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled { self?.pushPending() }
        }
    }

    private func pushPending() {
        guard isOnline else { return }
        for (id, v) in replica.deleted { send(.deleteProfile(id, version: v)) } // giữ cho tới khi Mac xác nhận qua cấu hình mới
        for id in replica.dirty where inFlight[id] == nil {
            guard let p = config.profile(id) else { continue }
            inFlight[id] = p
            send(.saveProfile(p))
        }
        if replica.orderDirty, replica.dirty.isEmpty { send(.reorderProfiles(config.profiles.map(\.id))); replica.orderSent() }
    }

    private func viewChanged() {
        persistSoon()
        send(.view(view))
    }

    // MARK: Hình ảnh

    private func assetURL(_ id: String) -> URL { directory.appendingPathComponent("assets/\(id)") }
    public func asset(_ id: String) -> Data? { AssetID.isValid(id) ? try? Data(contentsOf: assetURL(id)) : nil }

    @discardableResult
    public func storeAsset(_ d: Data) -> String {
        let id = AssetID.make(d)
        try? d.write(to: assetURL(id), options: .atomic)
        assetsRevision += 1
        return id
    }

    private func fetchMissingAssets() {
        for id in config.assetIDs where AssetID.isValid(id) && !requestedAssets.contains(id)
            && !FileManager.default.fileExists(atPath: assetURL(id).path) {
            requestedAssets.insert(id)
            send(.getAsset(id))
        }
    }

    // MARK: Xuất / nhập

    public func export(_ profiles: [Profile], kind: DeckArchive.Kind) throws -> DeckArchive {
        let a = DeckArchive.make(profiles, kind: kind, asset: asset)
        let needed = profiles.reduce(into: Set<String>()) { $0.formUnion($1.assetIDs) }
        guard needed.count == a.assets.count else { throw PairingError("Chưa tải đủ hình ảnh từ Mac. Kết nối Mac rồi thử lại.") }
        return a
    }

    /// Nhập profile. Luôn thêm bản mới, không ghi đè profile đang có.
    @discardableResult
    public func importArchive(_ data: Data) throws -> [Profile] {
        let a = try DeckArchive.decode(data)
        a.assets.values.forEach { storeAsset($0) }
        let added = a.profiles.map { p in
            p.duplicated(name: config.profiles.contains { $0.name == p.name } ? p.name + " (nhập)" : p.name)
        }
        added.forEach { replica.upsert($0) }
        changed()
        return added
    }

    /// Nhập các tệp profile được chép sẵn vào thư mục `inbox` của app (từ máy phát triển), đặt ngay sau profile đầu tiên.
    /// Gọi sau khi đã đồng bộ với Mac để không đè cấu hình.
    private func importInbox() {
        let dir = directory.appendingPathComponent("inbox")
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            defer { try? FileManager.default.removeItem(at: f) }
            guard let d = try? Data(contentsOf: f), let added = try? importArchive(d) else { log("Không nhập được \(f.lastPathComponent)"); continue }
            let new = added.map(\.id), old = config.profiles.map(\.id).filter { !new.contains($0) }
            reorderProfiles(Array(old.prefix(1)) + new + old.dropFirst())
            log("Đã nhập \(added.map(\.name).joined(separator: ", "))")
        }
    }

    // MARK: Lưu trữ

    private func persistSoon() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            self?.persistNow()
        }
    }
    public func persistNow() {
        saveTask?.cancel()
        saveTask = nil
        try? Wire.encode(replica).write(to: directory.appendingPathComponent("replica.json"), options: .atomic)
        try? Wire.encode(view).write(to: directory.appendingPathComponent("view.json"), options: .atomic)
    }
    private func persistMac() {
        if let mac { try? Wire.encode(mac).write(to: directory.appendingPathComponent("mac.json"), options: .atomic) }
    }
}

public struct PairingError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

extension DeckClient {
    /// Chỉ dùng trong kiểm thử, để gửi gói tin bất thường.
    func sendForTest(_ m: ClientMessage) { send(m) }
}
