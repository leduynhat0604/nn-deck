import AVFoundation
import NNDeckKit
import Observation
import Speech

/// Cuộc trò chuyện liền mạch: nghe, nghĩ, nói rồi tự nghe tiếp. Mic chỉ mở khi cuộc trò chuyện đang bật.
@MainActor @Observable
final class Conversation {
    enum Phase { case off, starting, listening, thinking, speaking }
    struct Turn: Identifiable, Equatable { let id = UUID(); var mine: Bool; var text: String; var note = false }

    private(set) var phase = Phase.off
    private(set) var turns: [Turn] = []
    private(set) var heard = ""
    private(set) var problem: String?
    private(set) var muted = false
    /// Việc cần người dùng chạm để đồng ý.
    var asking: (title: String, answer: (Bool) -> Void)?
    var context: () -> String = { "" }
    var brain: Brain = .local

    @ObservationIgnored private let client: DeckClient
    @ObservationIgnored private let audio = VoiceAudio()
    @ObservationIgnored private var history: [ChatMessage] = []
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var roundStart = Date()
    @ObservationIgnored private var dictated = DictationText()
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var chatID: UUID?
    @ObservationIgnored private var splitter = SentenceSplitter()
    @ObservationIgnored private var reply = ""
    @ObservationIgnored private var spoken = ""
    @ObservationIgnored private var calls: [ToolCall] = []
    @ObservationIgnored private var steps = 0
    @ObservationIgnored private var queued = 0
    @ObservationIgnored private var replying = false
    @ObservationIgnored private var ending = false
    @ObservationIgnored private var voice: AVSpeechSynthesisVoice?

    init(_ c: DeckClient) { client = c }
    var isOn: Bool { phase != .off }
    var speaks: Bool { VoiceAudio.available }

    // MARK: Bật và tắt

    func start() async {
        guard phase == .off else { return }
        phase = .starting; problem = nil; muted = false; ending = false
        client.onChat = { [weak self] id, e in self?.received(id, e) }
        guard speaks else { phase = .listening; return }
        guard await Self.speechAllowed(), await AVAudioApplication.requestRecordPermission() else {
            problem = "Cần cho phép Mic và Nhận dạng giọng nói. Mở Cài đặt của iPhone, chọn NN Deck để bật."; phase = .off; return
        }
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: "vi-VN"))
        guard recognizer?.isAvailable == true else { problem = "Chưa nhận dạng được tiếng Việt lúc này. Kiểm tra mạng rồi thử lại."; phase = .off; return }
        voice = VoiceAudio.voice()
        if let e = await audio.start() { problem = e; phase = .off; return }
        guard phase == .starting else { return audio.stop() }
        failures = 0
        phase = .listening
        listen()
    }

    func stop() {
        guard phase != .off else { return }
        if let id = chatID { client.stopChat(id) }
        chatID = nil; replying = false; queued = 0
        silence?.cancel()
        endRound()
        audio.stop()
        if let a = asking { asking = nil; a.answer(false) }
        heard = ""
        phase = .off
    }
    func clear() { turns = []; history = [] }
    func toggleMute() { muted.toggle(); if muted { heard = ""; silence?.cancel(); endRound() } else { listen() } }

    // MARK: Nghe

    private func endRound() { round += 1; audio.listen(to: nil); task?.cancel(); task = nil; dictated = DictationText() }

    private func listen() {
        endRound()
        guard isOn, speaks, !muted, let recognizer else { return }
        roundStart = Date()
        let mine = round, r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.addsPunctuation = true
        r.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        r.contextualStrings = Array(client.frequentApps.prefix(40).map(\.name))
        audio.listen(to: r)
        task = Self.recognize(recognizer, r) { [weak self] text, ended, over in Task { @MainActor in self?.heardSome(mine, text, ended, over) } }
    }

    private func heardSome(_ from: Int, _ new: String?, _ ended: Bool, _ over: Bool) {
        guard from == round, isOn else { return }
        if let new, !new.isEmpty {
            dictated.update(new, utteranceEnded: ended)
            let full = dictated.full.trimmingCharacters(in: .whitespacesAndNewlines)
            if phase == .listening { heard = full; waitForSilence() }
            else if EchoFilter.isInterruption(full, whileSaying: spoken) { interrupt(); heard = full; waitForSilence() }
        }
        if over { // Apple giới hạn độ dài mỗi lượt nghe: nghe tiếp ngay, giữ phần đã nói.
            failures = new == nil && Date().timeIntervalSince(roundStart) < 1.5 ? failures + 1 : 0
            if failures > 4 { problem = "Nhận dạng giọng nói đang lỗi. Thử lại sau ít phút."; return stop() }
            let keep = phase == .listening ? DictationText(dictated.full) : DictationText()
            listen()
            dictated = keep
        }
    }

    /// Ngừng nói hơn một giây là hết lượt; câu còn dở (chưa có dấu kết) được chờ thêm.
    private func waitForSilence() {
        silence?.cancel()
        let t = heard, closed = t.hasSuffix(".") || t.hasSuffix("?") || t.hasSuffix("!")
        silence = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(closed ? 900 : 1300))
            guard !Task.isCancelled, let self, self.phase == .listening, !self.heard.isEmpty else { return }
            self.say(self.heard)
        }
    }

    // MARK: Nghĩ

    /// Người dùng vừa nói hoặc gõ xong một lượt.
    func say(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, isOn else { return }
        if phase != .listening { interrupt() }
        silence?.cancel(); heard = ""; problem = nil
        turns.append(Turn(mine: true, text: t))
        history.append(ChatMessage(.user, t))
        steps = 0
        ask()
    }

    private func ask() {
        if history.count > 40 { history.removeFirst(history.count - 40); while let f = history.first, f.role != .user { history.removeFirst() } }
        let r = ChatRequest(brain: brain, messages: history, context: context())
        chatID = r.id; replying = true; reply = ""; calls = []; splitter = SentenceSplitter()
        if steps == 0 { spoken = "" }
        phase = .thinking
        if speaks { listen() } // lượt nghe mới, để nhận ra khi người dùng chen lời
        if !client.chat(r) { fail("Mất kết nối với Mac nên mình chưa trả lời được.") }
    }

    private func received(_ id: UUID, _ e: ChatEvent) {
        guard id == chatID else { return }
        switch e {
        case .text(let t):
            if reply.isEmpty { turns.append(Turn(mine: false, text: "")) }
            reply += t
            if let i = turns.indices.last { turns[i].text = reply.trimmingCharacters(in: .whitespacesAndNewlines) }
            splitter.add(t).forEach(speak)
        case .call(let c): calls.append(c)
        case .failed(let m): fail(m)
        case .done:
            if let rest = splitter.finish() { speak(rest) }
            if turns.last?.text.isEmpty == true { turns.removeLast() }
            history.append(ChatMessage(.assistant, reply, calls: calls.isEmpty ? nil : calls))
            chatID = nil
            if calls.isEmpty { replying = false; settle() } else { let c = calls; Task { await run(c) } }
        }
    }

    private func fail(_ m: String) { chatID = nil; replying = false; problem = m; if let l = turns.last, !l.mine, l.text.isEmpty { turns.removeLast() }; settle() }

    private func run(_ list: [ToolCall]) async {
        steps += 1
        let turn = history.count
        var allGood = true
        for c in list {
            let result = await perform(c)
            if result != "Thành công", result != "Được" { allGood = false }
            guard isOn, history.count >= turn else { return }
            history.append(ChatMessage(.tool, "\(c.name): \(result)"))
        }
        guard replying else { return } // người dùng đã chen lời
        // Việc đã xong và đã nói rồi thì nghe tiếp ngay; chỉ quay lại nghĩ khi có lỗi hoặc chưa nói câu nào.
        if allGood, !ending, reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            turns.append(Turn(mine: false, text: "Xong rồi nhé.")); replying = false; speak("Xong rồi nhé."); return settle()
        }
        if !allGood, steps < 4, !ending { ask() } else { replying = false; settle() }
    }

    // MARK: Nói

    private func speak(_ s: String) {
        spoken += " " + s
        guard speaks, s.contains(where: \.isLetter) || s.contains(where: \.isNumber) else { return }
        queued += 1
        phase = .speaking
        audio.say(s, voice: voice) { [weak self] in Task { @MainActor in guard let self else { return }; self.queued = max(0, self.queued - 1); self.settle() } }
    }

    /// Nói xong và nghĩ xong thì nghe tiếp, không cần bấm gì.
    private func settle() {
        guard isOn, queued == 0, !replying else { return }
        if ending { return stop() }
        guard phase != .listening else { return }
        phase = .listening
        listen()
    }

    /// Dừng trợ lý để nghe người dùng.
    func interrupt() {
        guard isOn, phase != .listening else { return }
        if let id = chatID { client.stopChat(id); if !reply.isEmpty { history.append(ChatMessage(.assistant, reply)) } }
        chatID = nil; replying = false; queued = 0; ending = false
        if let a = asking { asking = nil; a.answer(false) }
        audio.hush()
        phase = .listening
    }
    func tapped() { if phase == .thinking || phase == .speaking { interrupt(); if speaks { listen() } } }

    // MARK: Làm việc trên Mac

    private func perform(_ c: ToolCall) async -> String {
        guard let tool = AssistantTool(rawValue: c.name) else { return "Không có công cụ này" }
        let a = c.argument.trimmingCharacters(in: .whitespacesAndNewlines)
        switch tool {
        case .endConversation: ending = true; return "Được"
        case .openApp, .closeApp:
            guard let app = Self.best(a, client.apps.sorted { ($0.uses ?? 0) > ($1.uses ?? 0) }, \.name) else { return "Lỗi: Mac không có ứng dụng nào tên \(a)" }
            let close = tool == .closeApp
            if close { guard await confirm("Đóng \(app.name)?") else { return "Người dùng không đồng ý" } }
            let step = ActionStep(.app(AppAction(close ? .quit : .open, bundleID: app.bundleID, path: app.path, name: app.name)))
            return await act(DeckButton(title: app.name, actions: [step]), "\(close ? "Đóng" : "Mở") \(app.name)")
        case .runButton:
            let all = client.config.profiles.flatMap { p in p.allButtons.map { (p, $0) } }
            let mine = all.filter { $0.0.id == client.view.profileID } + all
            guard let (p, b) = Self.best(a, mine, \.1.title), !b.activeActions.isEmpty else { return "Lỗi: không có nút nào tên \(a)" }
            if b.needsConfirmation(longPress: false) { guard await confirm("Chạy “\(b.title)”?") else { return "Người dùng không đồng ý" } }
            return await act(b, "Bấm \(b.title)", in: p.id, confirmed: true)
        case .media:
            let map: [String: (SystemCommand, String)] = ["play_pause": (.playPause, "Phát hoặc dừng nhạc"), "next": (.nextTrack, "Bài sau"), "previous": (.previousTrack, "Bài trước"),
                                                          "volume_up": (.volumeUp, "Tăng âm lượng"), "volume_down": (.volumeDown, "Giảm âm lượng"), "mute": (.mute, "Tắt tiếng")]
            guard let (cmd, t) = map[a] else { return "Lỗi: không hiểu lệnh \(a)" }
            return await act(DeckButton(title: t, actions: [ActionStep(.system(cmd))]), t)
        case .webSearch:
            var u = URLComponents(string: "https://www.google.com/search")!
            u.queryItems = [.init(name: "q", value: a)]
            return await act(DeckButton(title: "Tìm", actions: [ActionStep(.web(WebAction([u.url!.absoluteString])))]), "Tìm “\(a)”")
        case .typeText:
            return await act(DeckButton(title: "Gõ", actions: [ActionStep(.text(TextAction(a, method: a.contains("\n") ? .paste : .type)))]), "Gõ “\(a.prefix(40))”")
        }
    }

    private func act(_ b: DeckButton, _ what: String, in p: UUID? = nil, confirmed: Bool = false) async -> String {
        let bad = await client.perform(b, in: p, confirmed: confirmed)
        turns.append(Turn(mine: false, text: bad.map { "\(what): \($0)" } ?? what, note: true))
        return bad.map { "Lỗi: \($0)" } ?? "Thành công"
    }

    private func confirm(_ t: String) async -> Bool {
        await withCheckedContinuation { c in asking = (t, { c.resume(returning: $0) }) }
    }
    func answer(_ yes: Bool) { if let a = asking { asking = nil; a.answer(yes) } }

    /// Khớp tên không phân biệt dấu và hoa thường: đúng hẳn, rồi bắt đầu bằng, rồi có chứa.
    static func best<T>(_ q: String, _ list: [T], _ name: (T) -> String) -> T? {
        func n(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "đ", with: "d") }
        let q = n(q)
        guard !q.isEmpty else { return nil }
        return list.first { n(name($0)) == q } ?? list.first { n(name($0)).hasPrefix(q) } ?? list.first { n(name($0)).contains(q) }
            ?? list.first { let t = n(name($0)); return t.count > 3 && q.contains(t) }
            // Sai số phiên bản, ví dụ hỏi Bridge 2027 khi máy có Bridge 2026.
            ?? (q.contains(where: \.isNumber) ? best(q.filter { !$0.isNumber }.trimmingCharacters(in: .whitespaces), list, name) : nil)
    }

    nonisolated private static func speechAllowed() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }
    nonisolated private static func recognize(_ s: SFSpeechRecognizer, _ r: SFSpeechAudioBufferRecognitionRequest, _ on: @escaping @Sendable (String?, Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        s.recognitionTask(with: r) { res, err in on(res?.bestTranscription.formattedString, res?.speechRecognitionMetadata != nil, err != nil || res?.isFinal == true) }
    }
}
