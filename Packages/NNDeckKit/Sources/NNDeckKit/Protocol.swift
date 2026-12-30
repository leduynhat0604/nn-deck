import Foundation

public enum NNDeckInfo {
    public static let protocolVersion = 1
    public static let defaultPort: UInt16 = 47800
    public static let bonjourType = "_decklink._tcp"
    /// Lệnh bấm nút cũ hơn mức này bị từ chối, kể cả khi mạng nghẽn rồi mới chuyển tới.
    public static let pressLifetime: TimeInterval = 3
    public static let maxAssetBytes = 1_500_000
    public static let maxPhotoBytes = 2_500_000
}

// MARK: - Bắt tay (chưa mã hoá, không chứa bí mật)

public enum Handshake: Codable, Sendable {
    case pairStart(version: Int, nonce: Data, deviceID: String, deviceName: String)
    case pairChallenge(nonce: Data, serverID: String, serverName: String)
    case pairShare(Data)
    case pairReply(Data)
    case pairConfirm(Data)
    case pairDone(Data)
    case sessionStart(version: Int, deviceID: String, ephemeral: Data, nonce: Data)
    case sessionAccept(ephemeral: Data, nonce: Data)
    case refused(Refusal)
}

public enum Refusal: String, Codable, Sendable, Error {
    case pairingClosed, wrongPIN, unknownDevice, versionMismatch, busy

    public var message: String {
        switch self {
        case .pairingClosed: return "Mac chưa bật chế độ ghép đôi. Trên Mac, mở NN Deck và chọn “Ghép thiết bị mới”."
        case .wrongPIN: return "Mã PIN không đúng."
        case .unknownDevice: return "Mac không còn nhận ra iPhone này. Hãy ghép đôi lại."
        case .versionMismatch: return "Phiên bản NN Deck trên iPhone và Mac không khớp. Hãy cập nhật cả hai."
        case .busy: return "Mac đang có quá nhiều kết nối. Thử lại sau giây lát."
        }
    }
}

public enum PairingBinding {
    public static func sessionID(client: Data, server: Data) -> Data { client + server }
    public static func initiator(id: String, name: String) -> Data { Data("\(id)\n\(name)".utf8) }
    public static func responder(id: String, name: String) -> Data { Data("\(id)\n\(name)".utf8) }
    public static let context = Data("DeckLink pairing v1".utf8)
}

public enum SessionBinding {
    public static func transcript(deviceID: String, clientKey: Data, clientNonce: Data, serverKey: Data, serverNonce: Data) -> Data {
        Data("DeckLink session v1|\(deviceID)|".utf8) + clientKey + clientNonce + serverKey + serverNonce
    }
}

// MARK: - Tin nhắn trong kênh mã hoá

public enum Gesture: String, Codable, Sendable { case tap, long, down, up }

public struct Press: Codable, Sendable {
    public var id: UUID
    public var profileID: UUID
    public var buttonID: UUID
    public var gesture: Gesture
    /// Thời điểm bấm theo đồng hồ của Mac.
    public var issuedAt: Double
    public var confirmed: Bool
    public init(id: UUID = UUID(), profileID: UUID, buttonID: UUID, gesture: Gesture, issuedAt: Double, confirmed: Bool) {
        self.id = id; self.profileID = profileID; self.buttonID = buttonID
        self.gesture = gesture; self.issuedAt = issuedAt; self.confirmed = confirmed
    }
}

public struct TestRun: Codable, Sendable {
    public var id: UUID
    public var profileID: UUID
    public var steps: [ActionStep]
    public var stopOnError: Bool
    public var issuedAt: Double
    public var confirmed: Bool
    public init(id: UUID = UUID(), profileID: UUID, steps: [ActionStep], stopOnError: Bool, issuedAt: Double, confirmed: Bool) {
        self.id = id; self.profileID = profileID; self.steps = steps
        self.stopOnError = stopOnError; self.issuedAt = issuedAt; self.confirmed = confirmed
    }
}

public enum RunState: Codable, Equatable, Sendable {
    case running(step: Int, of: Int)
    case waitingApproval
    case done
    case failed(String)
    case cancelled

    public var isFinal: Bool {
        switch self { case .running, .waitingApproval: return false; default: return true }
    }
}

public struct RunStatus: Codable, Sendable {
    public var id: UUID
    public var state: RunState
    public init(id: UUID, state: RunState) { self.id = id; self.state = state }
}

public struct AppInfo: Codable, Identifiable, Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public var path: String
    public var running: Bool
    /// Có hiện trên Dock hay không, và có đang ở phía trước không. nil khi Mac dùng bản cũ chưa gửi thông tin này.
    public var inDock: Bool?
    public var front: Bool?
    /// Số lần dùng và lần dùng gần nhất do macOS ghi lại.
    public var uses: Int?
    public var lastUsed: Double?
    public var id: String { path }
    public init(bundleID: String, name: String, path: String, running: Bool, inDock: Bool? = nil, front: Bool? = nil) {
        self.bundleID = bundleID; self.name = name; self.path = path; self.running = running
        self.inDock = inDock; self.front = front
    }
}

/// Một mục menu có phím tắt trong ứng dụng đang mở.
public struct MenuItem: Codable, Identifiable, Equatable, Sendable {
    public var path: [String]
    public var hotkey: Hotkey
    public var enabled: Bool
    public var id: String { path.joined(separator: "\u{1F}") }
    public var title: String { path.last ?? "" }
    public init(path: [String], hotkey: Hotkey, enabled: Bool) { self.path = path; self.hotkey = hotkey; self.enabled = enabled }
}

public struct AppMenu: Codable, Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public var path: String
    public var items: [MenuItem]
    public var problem: String?
    public init(bundleID: String, name: String, path: String, items: [MenuItem], problem: String? = nil) {
        self.bundleID = bundleID; self.name = name; self.path = path; self.items = items; self.problem = problem
    }
}

public struct BackupInfo: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var date: Date
    public var profiles: Int
    public init(id: String, date: Date, profiles: Int) { self.id = id; self.date = date; self.profiles = profiles }
}

public struct MacStatus: Codable, Equatable, Sendable {
    public var accessibility: Bool
    public var scriptsAllowed: Bool
    public var frontApp: String?
    /// nil khi Mac dùng bản cũ chưa nhận được ảnh.
    public var canPasteImage: Bool?
    /// Bản mới đã nằm sẵn trên Mac, chỉ cần khởi động lại NN Deck.
    public var updateReady: Bool?
    public init(accessibility: Bool = false, scriptsAllowed: Bool = false, frontApp: String? = nil, canPasteImage: Bool? = nil, updateReady: Bool? = nil) {
        self.accessibility = accessibility; self.scriptsAllowed = scriptsAllowed; self.frontApp = frontApp; self.canPasteImage = canPasteImage; self.updateReady = updateReady
    }
}

public struct SaveResult: Codable, Sendable {
    public var profileID: UUID
    public var accepted: Bool
    /// Phiên bản hiện có trên Mac; nil nếu profile đã bị xoá trên Mac.
    public var current: Profile?
    public var missingAssets: [String]
    public init(profileID: UUID, accepted: Bool, current: Profile?, missingAssets: [String]) {
        self.profileID = profileID; self.accepted = accepted; self.current = current; self.missingAssets = missingAssets
    }
}

public struct Welcome: Codable, Sendable {
    public var serverName: String
    public var agentVersion: String
    public var serverTime: Double
    public var status: MacStatus
    public var config: DeckConfig
    public var view: ViewState?
    /// Các địa chỉ IP của Mac trong mạng nội bộ, để iPhone gọi thẳng khi không tự tìm được.
    public var addresses: [String]?
    public init(serverName: String, agentVersion: String, serverTime: Double, status: MacStatus, config: DeckConfig, view: ViewState?, addresses: [String]? = nil) {
        self.serverName = serverName; self.agentVersion = agentVersion; self.serverTime = serverTime
        self.status = status; self.config = config; self.view = view; self.addresses = addresses
    }
}

public enum ClientMessage: Codable, Sendable {
    case ready(model: String, appVersion: String, view: ViewState?)
    case press(Press)
    case test(TestRun)
    case cancel(UUID)
    case cancelAll
    case view(ViewState)
    case saveProfile(Profile)
    case deleteProfile(UUID, version: Int)
    case reorderProfiles([UUID])
    case putAsset(id: String, data: Data)
    case getAsset(String)
    case listApps
    case appIcon(path: String)
    case listShortcuts
    case recordHotkey
    case stopRecording
    case listBackups
    case makeBackup
    case restoreBackup(String)
    /// Dán ảnh vào ứng dụng đang ở phía trước.
    case pasteImage(id: UUID, data: Data, issuedAt: Double)
    case macInfo
    case restartAgent
    case brains
    case chat(ChatRequest)
    case chatStop(UUID)
    case readMenu
    case pressMenu(MenuItem, app: String, issuedAt: Double)
    case screen(ScreenCommand)
    case ping(Double)
}

public enum ServerMessage: Codable, Sendable {
    case welcome(Welcome)
    case config(DeckConfig)
    case saved(SaveResult)
    case run(RunStatus)
    case navigate(Navigation)
    case status(MacStatus)
    case asset(id: String, data: Data?)
    case apps([AppInfo])
    case appIcon(path: String, data: Data?)
    case shortcuts([String])
    case recorded(Hotkey?)
    case backups([BackupInfo])
    case notice(String)
    case macInfo(MacInfo)
    case brains([BrainStatus])
    case chat(UUID, ChatEvent)
    case menu(AppMenu?)
    case menuPressed(String, problem: String?)
    case screen(ScreenUpdate)
    case pong(Double, serverTime: Double)
}

public enum Wire {
    public static func encode<T: Encodable>(_ v: T) throws -> Data { try JSONEncoder().encode(v) }
    public static func decode<T: Decodable>(_ t: T.Type, _ d: Data) throws -> T { try JSONDecoder().decode(t, from: d) }
}
