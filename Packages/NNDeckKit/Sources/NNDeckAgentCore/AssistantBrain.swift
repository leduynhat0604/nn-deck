import AppKit
import NNDeckKit

/// Phần suy nghĩ của trợ lý, chạy trên Mac: Ollama tại chỗ, hoặc lệnh `claude` chính thức nếu người dùng đã đăng nhập nó.
/// Lớp này không tự làm gì trên Mac; nó chỉ trả lời và đề nghị việc cần làm để iPhone thực hiện.
@MainActor
public final class AssistantBrain {
    private var running: [UUID: Task<Void, Never>] = [:]
    nonisolated let ollama: URL
    nonisolated let claude: URL?

    nonisolated public init(ollama: URL = URL(string: "http://127.0.0.1:11434")!, claude: URL? = nil) {
        self.ollama = ollama
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        self.claude = claude ?? ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    nonisolated static let rules = """
    Bạn là trợ lý giọng nói riêng của người dùng, sống trong ứng dụng NN Deck trên iPhone và điều khiển được máy Mac của họ. \
    Luôn nói tiếng Việt tự nhiên như một người bạn thông minh: xưng "mình", gọi người dùng là "bạn" trừ khi họ muốn khác. \
    Câu trả lời được đọc thành tiếng nên chỉ 1 đến 3 câu ngắn, không danh sách, không ký hiệu, không biểu tượng cảm xúc, không đọc địa chỉ web. Giải thích dài hơn khi được yêu cầu. \
    Nhớ những gì đã nói, chủ động góp ý, và chỉ hỏi lại khi thật sự thiếu thông tin. \
    Khi người dùng nhờ một việc trên Mac thì gọi công cụ ngay. Chỉ nói đã làm xong sau khi công cụ báo thành công; nếu báo lỗi thì nói thật. \
    Không bịa số liệu: thời tiết, giờ và lưu lượng chỉ lấy từ phần Thông tin hiện tại. Nếu không biết thì nói không biết.
    """

    nonisolated static let toolGuide = """


    Để làm việc trên Mac, viết đúng dạng [[tên_công_cụ|tham số]] ở cuối câu trả lời rồi dừng. Kết quả sẽ được gửi lại. Các công cụ:
    \(AssistantTool.allCases.map { "\($0.rawValue): \($0.description)" }.joined(separator: "\n"))
    Ví dụ:
    Người dùng: mở Photoshop đi. Bạn: [[open_app|Photoshop]]
    Người dùng: nhạc to quá. Bạn: Để mình giảm bớt. [[media|volume_down]]
    Người dùng: bấm nút Lưu. Bạn: [[run_button|Lưu]]
    Người dùng: tìm trên mạng giá Sony A7. Bạn: [[web_search|giá Sony A7]]
    Người dùng: mình đi ngủ đây. Bạn: Chúc bạn ngủ ngon nhé. [[end_conversation|]]
    Chỉ dùng công cụ khi người dùng nhờ làm việc đó. Câu hỏi, xin ý kiến hay tâm sự thì tự trả lời, không tìm trên mạng. \
    Nếu Thông tin hiện tại không có số liệu được hỏi thì nói là chưa có, không lấy số của thứ khác.
    """

    func ask(_ r: ChatRequest, _ emit: @escaping @MainActor (ChatEvent) -> Void) {
        running[r.id] = Task { [self] in
            do {
                if r.brain == .claude { try await askClaude(r, emit) } else { try await askOllama(r, emit) }
                if !Task.isCancelled { emit(.done) }
            } catch { if !Task.isCancelled { emit(.failed((error as? AgentError)?.message ?? error.localizedDescription)) } }
            running[r.id] = nil
        }
    }
    func stop(_ id: UUID) { running.removeValue(forKey: id)?.cancel() }
    func stopAll() { running.values.forEach { $0.cancel() }; running = [:] }

    // MARK: Tình trạng

    nonisolated func status() async -> [BrainStatus] {
        async let c = claudeStatus()
        async let l = localStatus()
        return await [c, l]
    }
    nonisolated private func localStatus() async -> BrainStatus {
        do { let m = try await model(launch: true); return BrainStatus(.local, ready: true, detail: m) }
        catch { return BrainStatus(.local, ready: false, detail: (error as? AgentError)?.message ?? error.localizedDescription) }
    }
    nonisolated private func claudeStatus() async -> BrainStatus {
        guard let claude else { return BrainStatus(.claude, ready: false, detail: "Chưa cài lệnh claude trên Mac.") }
        let out = await withCheckedContinuation { (c: CheckedContinuation<Data, Never>) in
            DispatchQueue.global().async {
                let p = Self.process(claude, ["auth", "status"]), o = Pipe()
                p.standardOutput = o
                guard (try? p.run()) != nil else { return c.resume(returning: Data()) }
                DispatchQueue.global().asyncAfter(deadline: .now() + 8) { if p.isRunning { p.terminate() } }
                c.resume(returning: o.fileHandleForReading.readDataToEndOfFile())
            }
        }
        let ok = ((try? JSONSerialization.jsonObject(with: out)) as? [String: Any])?["loggedIn"] as? Bool ?? false
        return BrainStatus(.claude, ready: ok, detail: ok ? "Đã đăng nhập" : "Lệnh claude trên Mac chưa đăng nhập.")
    }

    // MARK: Ollama

    nonisolated private func model(launch: Bool) async throws -> String {
        struct Tags: Decodable { struct M: Decodable { var name: String; var size: Int; var capabilities: [String]? }; var models: [M] }
        var tried = !launch
        for _ in 0..<12 {
            var q = URLRequest(url: ollama.appendingPathComponent("api/tags")); q.timeoutInterval = 3
            if let (d, _) = try? await URLSession.shared.data(for: q), let t = try? JSONDecoder().decode(Tags.self, from: d) {
                let limit = Int(Double(ProcessInfo.processInfo.physicalMemory) * 0.45)
                guard let m = t.models.filter({ $0.capabilities?.contains("tools") == true && $0.size < limit }).max(by: { $0.size < $1.size }) else {
                    throw AgentError("Ollama chưa có mô hình dùng được công cụ.")
                }
                return m.name
            }
            if !tried {
                tried = true
                guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") else { throw AgentError("Chưa cài Ollama trên Mac.") }
                let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.hides = true
                _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: c)
            }
            try await Task.sleep(for: .milliseconds(700))
        }
        throw AgentError("Ollama trên Mac không phản hồi.")
    }

    nonisolated private func askOllama(_ r: ChatRequest, _ emit: @escaping @MainActor (ChatEvent) -> Void) async throws {
        let name = try await model(launch: true)
        var msgs = [["role": "system", "content": Self.rules + Self.toolGuide + "\n\nThông tin hiện tại:\n" + r.context]]
        for m in r.messages {
            let calls = (m.calls ?? []).map { "[[\($0.name)|\($0.argument)]]" }.joined()
            // Mô hình nhỏ gọi công cụ kiểu có sẵn bị lỗi cú pháp với tiếng Việt, nên dùng chung cách viết [[ ]] với Claude.
            msgs.append(m.role == .tool ? ["role": "user", "content": "(Kết quả công cụ) " + m.text] : ["role": m.role.rawValue, "content": m.text + calls])
        }
        let strict = !Self.wantsForeign(r.messages.last { $0.role == .user }?.text ?? "")
        if strict, let k = msgs.lastIndex(where: { $0["role"] == "user" }) { msgs[k]["content"]! += Self.reminder }
        var tags = TagParser(), said = ""
        // Mô hình nhỏ đôi khi trượt sang chữ Hán hay chữ Nga giữa câu. Chỉ gửi đi từng câu đã trọn; câu nào trượt thì bỏ cả câu và cho viết lại.
        for attempt in 0..<5 {
            var q = URLRequest(url: ollama.appendingPathComponent("api/chat"))
            q.httpMethod = "POST"; q.timeoutInterval = 90
            q.httpBody = try JSONSerialization.data(withJSONObject: ["model": name, "messages": said.isEmpty ? msgs : msgs + [["role": "assistant", "content": said]], "stream": true, "keep_alive": "20m",
                                                                     "options": ["num_ctx": 8192, "temperature": 0.3 + 0.1 * Double(attempt)]] as [String: Any])
            let (bytes, res) = try await URLSession.shared.bytes(for: q)
            guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw AgentError("Ollama trả lời lỗi.") }
            var slipped = false, part = ""
            for try await line in bytes.lines {
                guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], let m = o["message"] as? [String: Any],
                      let t = m["content"] as? String, !t.isEmpty else { continue }
                part += t
                if strict, Self.slipped(part) { slipped = true; break }
                if let e = part.lastIndex(where: { ".!?\n".contains($0) }) {
                    let whole = String(part[...e])
                    part = String(part[part.index(after: e)...]); said += whole
                    for x in tags.add(whole) { await emit(x) }
                }
            }
            if !slipped { said += part; for x in tags.add(part) { await emit(x) }; break }
        }
        for x in tags.finish() { await emit(x) }
        if said.isEmpty { await emit(.text("Mình chưa nghĩ ra câu trả lời, bạn nói lại giúp mình nhé.")) }
    }

    nonisolated static let reminder = "\n\n(Trả lời hoàn toàn bằng tiếng Việt có dấu, tuyệt đối không dùng chữ Trung Quốc.)"
    /// Có chữ nước ngoài trong lời nói. Tham số công cụ thì được, vì tên ứng dụng có thể là chữ Nhật.
    nonisolated static func slipped(_ s: String) -> Bool {
        s.replacingOccurrences(of: "\\[\\[[^\\]]*(\\]\\]|$)", with: "", options: .regularExpression).contains(where: isForeign)
    }

    /// Chữ Nga, Nhật, Hán hay Hàn.
    nonisolated static func isForeign(_ c: Character) -> Bool {
        c.unicodeScalars.contains { (0x400...0x52F).contains($0.value) || (0x3000...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
    }
    /// Người dùng tự viết chữ nước ngoài hoặc nhờ dịch thì không chặn.
    nonisolated static func wantsForeign(_ s: String) -> Bool {
        s.contains(where: isForeign) || s.range(of: "tiếng|tieng|dịch|dich |nhật|kanji|chữ hán|nihon", options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: Claude

    /// Không cho lệnh claude dùng công cụ, tệp hay cấu hình nào trên máy: nó chỉ trả lời.
    nonisolated private static func process(_ exe: URL, _ args: [String]) -> Process {
        let p = Process(), env = ProcessInfo.processInfo.environment
        p.executableURL = exe; p.arguments = args
        p.environment = ["HOME": env["HOME"] ?? NSHomeDirectory(), "USER": NSUserName(), "PATH": "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin", "TERM": "dumb"]
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        p.standardInput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        return p
    }

    nonisolated private func askClaude(_ r: ChatRequest, _ emit: @escaping @MainActor (ChatEvent) -> Void) async throws {
        guard let claude else { throw AgentError("Chưa cài lệnh claude trên Mac.") }
        let system = Self.rules + Self.toolGuide
        let talk = r.messages.map { m in
            switch m.role {
            case .user: "Người dùng: " + m.text
            case .assistant: "Trợ lý: " + m.text + (m.calls ?? []).map { " [[\($0.name)|\($0.argument)]]" }.joined()
            case .tool: "Kết quả công cụ: " + m.text
            }
        }.joined(separator: "\n")
        let p = Self.process(claude, ["-p", "Thông tin hiện tại:\n\(r.context)\n\nCuộc trò chuyện:\n\(talk)\n\nTrả lời lượt tiếp theo với vai Trợ lý, không ghi tên vai.",
                                      "--model", "sonnet", "--tools", "", "--setting-sources", "", "--strict-mcp-config", "--no-session-persistence",
                                      "--output-format", "stream-json", "--include-partial-messages", "--verbose", "--system-prompt", system])
        let out = Pipe()
        p.standardOutput = out
        try p.run()
        try await withTaskCancellationHandler {
            var tags = TagParser(), failure: String?
            for try await line in out.fileHandleForReading.bytes.lines {
                guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                if let e = o["event"] as? [String: Any], let d = e["delta"] as? [String: Any], let t = d["text"] as? String { for x in tags.add(t) { await emit(x) } }
                if o["type"] as? String == "result", o["is_error"] as? Bool == true { failure = o["result"] as? String ?? "" }
            }
            for x in tags.finish() { await emit(x) }
            if let failure {
                throw AgentError(failure.lowercased().contains("auth") ? "Lệnh claude trên Mac chưa đăng nhập." : "Claude báo lỗi: \(failure.prefix(160))")
            }
        } onCancel: { if p.isRunning { p.terminate() } }
    }
}

/// Tách [[công_cụ|tham số]] ra khỏi lời nói khi chữ còn đang tới.
struct TagParser {
    private var buffer = ""
    mutating func add(_ s: String) -> [ChatEvent] {
        buffer += s
        var out: [ChatEvent] = []
        while true {
            guard let a = buffer.range(of: "[[") else {
                let keep = buffer.hasSuffix("[") ? 1 : 0 // có thể là nửa đầu của "[["
                let t = String(buffer.dropLast(keep))
                if !t.isEmpty { out.append(.text(t)) }
                buffer = String(buffer.suffix(keep))
                return out
            }
            if a.lowerBound > buffer.startIndex { out.append(.text(String(buffer[..<a.lowerBound]))); buffer = String(buffer[a.lowerBound...]) }
            guard let b = buffer.range(of: "]]") else { return out }
            let parts = buffer[buffer.index(buffer.startIndex, offsetBy: 2)..<b.lowerBound].split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            out.append(.call(ToolCall(name: parts[0], argument: parts.count > 1 ? parts[1] : "")))
            buffer = String(buffer[b.upperBound...])
        }
    }
    mutating func finish() -> [ChatEvent] { defer { buffer = "" }; return buffer.isEmpty || buffer.hasPrefix("[[") ? [] : [.text(buffer)] }
}
