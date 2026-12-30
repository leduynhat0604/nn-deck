import Foundation

/// Một việc trợ lý muốn làm. iPhone thực hiện qua đúng bộ máy chạy lệnh đã có, kèm bước xác nhận khi cần.
public struct ToolCall: Codable, Equatable, Sendable {
    public var name: String
    public var argument: String
    public init(name: String, argument: String) { self.name = name; self.argument = argument }
}

public struct ChatMessage: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant, tool }
    public var role: Role
    public var text: String
    public var calls: [ToolCall]?
    public init(_ role: Role, _ text: String, calls: [ToolCall]? = nil) { self.role = role; self.text = text; self.calls = calls }
}

public enum Brain: String, Codable, CaseIterable, Sendable {
    case claude, local
    public var title: String { self == .claude ? "Claude" : "Chạy trên Mac (Ollama)" }
}

public struct BrainStatus: Codable, Equatable, Sendable {
    public var brain: Brain
    public var ready: Bool
    public var detail: String
    public init(_ b: Brain, ready: Bool, detail: String) { brain = b; self.ready = ready; self.detail = detail }
}

public struct ChatRequest: Codable, Equatable, Sendable {
    public var id: UUID
    public var brain: Brain
    public var messages: [ChatMessage]
    /// Giờ, thời tiết, ứng dụng... tại lúc hỏi.
    public var context: String
    public init(id: UUID = UUID(), brain: Brain, messages: [ChatMessage], context: String) { self.id = id; self.brain = brain; self.messages = messages; self.context = context }
}

public enum ChatEvent: Codable, Equatable, Sendable {
    case text(String)
    case call(ToolCall)
    case done
    case failed(String)
}

public enum AssistantTool: String, CaseIterable, Sendable {
    case openApp = "open_app", closeApp = "close_app", runButton = "run_button", media, webSearch = "web_search", typeText = "type_text", endConversation = "end_conversation"
    public var description: String {
        switch self {
        case .openApp: "Mở hoặc chuyển sang một ứng dụng trên Mac. Tham số: tên ứng dụng"
        case .closeApp: "Đóng một ứng dụng trên Mac. Tham số: tên ứng dụng"
        case .runButton: "Bấm một nút trên deck. Tham số: đúng tên một nút trong danh sách nút"
        case .media: "Điều khiển nhạc và âm lượng. Tham số là một trong: play_pause, next, previous, volume_up, volume_down, mute"
        case .webSearch: "Mở trình duyệt trên Mac và tìm trên Google. Tham số: từ khoá"
        case .typeText: "Gõ chữ vào ứng dụng đang ở phía trước trên Mac. Tham số: nội dung cần gõ"
        case .endConversation: "Kết thúc trò chuyện khi người dùng chào tạm biệt. Tham số: để trống"
        }
    }
}

/// Tách lời trợ lý thành từng câu ngay khi chữ đang tới, để đọc được sớm.
public struct SentenceSplitter: Sendable {
    private var buffer = ""
    public init() {}
    public mutating func add(_ s: String) -> [String] {
        buffer += s
        var out: [String] = []
        while let end = cut() {
            let t = String(buffer[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            buffer = String(buffer[end...])
            if !t.isEmpty { out.append(t) }
        }
        return out
    }
    public mutating func finish() -> String? {
        let t = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        buffer = ""
        return t.isEmpty ? nil : t
    }
    /// Dấu chấm giữa số ("3.5") không kết thúc câu, nên cần thấy khoảng trắng phía sau.
    private func cut() -> String.Index? {
        var i = buffer.startIndex
        while i < buffer.endIndex {
            let n = buffer.index(after: i), c = buffer[i]
            if c == "\n" { return n }
            if n < buffer.endIndex, buffer[n].isWhitespace {
                if ".!?…".contains(c) { return n }
                if ",;:".contains(c), buffer.distance(from: buffer.startIndex, to: i) > 70 { return n }
            }
            i = n
        }
        return nil
    }
}

/// Phân biệt lời người dùng chen vào với tiếng loa của chính trợ lý lọt vào mic.
public enum EchoFilter {
    static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
    public static func isInterruption(_ heard: String, whileSaying spoken: String) -> Bool {
        let said = Set(words(spoken)), h = words(heard)
        let new = h.filter { !said.contains($0) }.count
        return new >= 2 && new * 2 >= h.count
    }
}
