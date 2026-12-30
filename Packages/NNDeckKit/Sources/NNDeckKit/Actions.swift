import Foundation

public struct ActionStep: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var enabled: Bool
    /// Thời gian chờ trước khi chạy bước này (mili giây).
    public var delayMs: Int
    public var action: DeckAction

    public static let maxDelayMs = 600_000

    public init(id: UUID = UUID(), enabled: Bool = true, delayMs: Int = 0, _ action: DeckAction) {
        self.id = id; self.enabled = enabled; self.delayMs = delayMs; self.action = action
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.value(.id, UUID())
        enabled = try c.value(.enabled, true)
        delayMs = try c.value(.delayMs, 0).clamped(to: 0...Self.maxDelayMs)
        action = try c.decode(DeckAction.self, forKey: .action)
    }

    func withNewID() -> ActionStep { var s = self; s.id = UUID(); return s }

    func remapped(_ map: [UUID: UUID]) -> ActionStep {
        guard case .navigate(let n) = action else { return self }
        var s = self
        switch n {
        case .openFolder(let id): s.action = .navigate(.openFolder(map[id] ?? id))
        case .profile(let id): s.action = .navigate(.profile(map[id] ?? id))
        default: break
        }
        return s
    }
}

public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = Modifiers(rawValue: 1)
    public static let shift = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    public static let control = Modifiers(rawValue: 8)
    public static let fn = Modifiers(rawValue: 16)

    public var symbols: String {
        (contains(.fn) ? "fn " : "") + (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
            + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

public struct Hotkey: Codable, Equatable, Hashable, Sendable {
    /// Tên phím logic, ví dụ "c", "[", "space", "f5", "left". Xem `KeyTable`.
    public var key: String
    public var modifiers: Modifiers
    /// Giữ phím xuống cho tới khi nhấc tay khỏi nút.
    public var hold: Bool

    public init(_ key: String, _ modifiers: Modifiers = [], hold: Bool = false) {
        self.key = key; self.modifiers = modifiers; self.hold = hold
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.value(.key, "")
        modifiers = try c.value(.modifiers, [])
        hold = try c.value(.hold, false)
    }

    public var display: String { modifiers.symbols + KeyTable.display(key) }
}

public struct TextAction: Codable, Equatable, Sendable {
    public enum Method: String, Codable, Sendable { case type, paste }
    public var text: String
    public var method: Method
    public var pressReturn: Bool

    public init(_ text: String, method: Method = .type, pressReturn: Bool = false) {
        self.text = text; self.method = method; self.pressReturn = pressReturn
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.value(.text, "")
        method = (try? c.decode(Method.self, forKey: .method)) ?? .type
        pressReturn = try c.value(.pressReturn, false)
    }
}

public struct ClipboardAction: Codable, Equatable, Sendable {
    public enum Op: String, Codable, CaseIterable, Sendable { case copy, cut, paste, pastePlain, set, clear }
    public var op: Op
    public var text: String
    public init(_ op: Op, text: String = "") { self.op = op; self.text = text }
}

public struct AppAction: Codable, Equatable, Sendable {
    public enum Op: String, Codable, CaseIterable, Sendable { case open, activate, hide, quit, forceQuit }
    public var op: Op
    public var bundleID: String
    /// Đường dẫn tới .app, dùng khi không có bundle ID hoặc khi muốn chỉ đích danh một phiên bản.
    public var path: String
    public var name: String
    public init(_ op: Op = .open, bundleID: String = "", path: String = "", name: String = "") {
        self.op = op; self.bundleID = bundleID; self.path = path; self.name = name
    }
}

public struct WebAction: Codable, Equatable, Sendable {
    public var urls: [String]
    public init(_ urls: [String]) { self.urls = urls }

    /// Chỉ chấp nhận http/https; tự thêm https:// khi người dùng gõ thiếu.
    public static func normalize(_ raw: String) -> URL? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        guard let url = URL(string: s.contains("://") ? s : "https://" + s),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}

public enum SystemCommand: String, Codable, CaseIterable, Sendable {
    case volumeUp, volumeDown, mute
    case playPause, nextTrack, previousTrack
    case screenshotFull, screenshotArea, screenshotPanel
    case lockScreen, displaySleep, sleep
    case emptyTrash
    case missionControl, showDesktop
    case activityMonitor, finder, systemSettings
}

public struct ScriptAction: Codable, Equatable, Sendable {
    public var source: String
    public init(_ source: String) { self.source = source }
}

public struct ShortcutAction: Codable, Equatable, Sendable {
    public var name: String
    public init(_ name: String) { self.name = name }
}

public struct MIDIAction: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case note, controlChange, programChange }
    public var kind: Kind
    public var channel: Int
    public var number: Int
    public var value: Int
    public init(_ kind: Kind = .note, channel: Int = 1, number: Int = 60, value: Int = 127) {
        self.kind = kind; self.channel = channel; self.number = number; self.value = value
    }
}

public struct HTTPAction: Codable, Equatable, Sendable {
    public var method: String
    public var url: String
    public var headers: [String: String]
    public var body: String
    public init(method: String = "POST", url: String = "", headers: [String: String] = [:], body: String = "") {
        self.method = method; self.url = url; self.headers = headers; self.body = body
    }
}

/// Bấm một mục trong thanh menu của ứng dụng, hữu ích khi phím tắt khác nhau giữa các phiên bản.
public struct MenuAction: Codable, Equatable, Sendable {
    public var path: [String]
    public init(_ path: [String]) { self.path = path }
}

public enum Navigation: Codable, Equatable, Sendable {
    case nextPage, previousPage, back
    case page(Int)
    case profile(UUID)
    case openFolder(UUID)
}

public enum DeckAction: Equatable, Sendable {
    case hotkey(Hotkey)
    case text(TextAction)
    case clipboard(ClipboardAction)
    case app(AppAction)
    case web(WebAction)
    case system(SystemCommand)
    case wait(Int)
    case menu(MenuAction)
    case appleScript(ScriptAction)
    case shortcut(ShortcutAction)
    case shell(ScriptAction)
    case midi(MIDIAction)
    case http(HTTPAction)
    case navigate(Navigation)
    /// Loại action của phiên bản mới hơn: giữ nguyên dữ liệu để không làm mất cấu hình.
    case unsupported(type: String, data: JSONValue)

    public var isNavigation: Bool { if case .navigate = self { return true } else { return false } }

    public var isDestructive: Bool {
        switch self {
        case .system(.emptyTrash), .system(.sleep): return true
        case .app(let a): return a.op == .forceQuit
        default: return false
        }
    }

    /// Cần quyền Accessibility để thực thi.
    public var needsAccessibility: Bool {
        switch self {
        case .hotkey, .text, .menu: return true
        case .clipboard(let c): return c.op != .set && c.op != .clear
        case .system(let s):
            return [.playPause, .nextTrack, .previousTrack, .screenshotFull, .screenshotArea, .screenshotPanel,
                    .lockScreen].contains(s)
        default: return false
        }
    }
}

extension DeckAction: Codable {
    private enum K: String, CodingKey { case type, data }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let type = try c.decode(String.self, forKey: .type)
        func d<T: Decodable>(_ t: T.Type) throws -> T { try c.decode(t, forKey: .data) }
        do {
            switch type {
            case "hotkey": self = .hotkey(try d(Hotkey.self))
            case "text": self = .text(try d(TextAction.self))
            case "clipboard": self = .clipboard(try d(ClipboardAction.self))
            case "app": self = .app(try d(AppAction.self))
            case "web": self = .web(try d(WebAction.self))
            case "system": self = .system(try d(SystemCommand.self))
            case "wait": self = .wait(try d(Int.self).clamped(to: 0...ActionStep.maxDelayMs))
            case "menu": self = .menu(try d(MenuAction.self))
            case "appleScript": self = .appleScript(try d(ScriptAction.self))
            case "shortcut": self = .shortcut(try d(ShortcutAction.self))
            case "shell": self = .shell(try d(ScriptAction.self))
            case "midi": self = .midi(try d(MIDIAction.self))
            case "http": self = .http(try d(HTTPAction.self))
            case "navigate": self = .navigate(try d(Navigation.self))
            default: self = .unsupported(type: type, data: try c.value(.data, .null))
            }
        } catch is DecodingError {
            self = .unsupported(type: type, data: try c.value(.data, .null))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        func e<T: Encodable>(_ type: String, _ v: T) throws {
            try c.encode(type, forKey: .type)
            try c.encode(v, forKey: .data)
        }
        switch self {
        case .hotkey(let v): try e("hotkey", v)
        case .text(let v): try e("text", v)
        case .clipboard(let v): try e("clipboard", v)
        case .app(let v): try e("app", v)
        case .web(let v): try e("web", v)
        case .system(let v): try e("system", v)
        case .wait(let v): try e("wait", v)
        case .menu(let v): try e("menu", v)
        case .appleScript(let v): try e("appleScript", v)
        case .shortcut(let v): try e("shortcut", v)
        case .shell(let v): try e("shell", v)
        case .midi(let v): try e("midi", v)
        case .http(let v): try e("http", v)
        case .navigate(let v): try e("navigate", v)
        case .unsupported(let t, let v): try e(t, v)
        }
    }
}

public indirect enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}
