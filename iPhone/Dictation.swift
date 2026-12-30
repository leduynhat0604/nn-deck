import AVFoundation
import NNDeckKit
import Speech

/// Mic chạy trên hàng đợi riêng: mở phiên âm thanh có thể mất vài giây và không được làm đứng giao diện.
private final class Microphone: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nndeck.mic")
    private let engine = AVAudioEngine()
    private var active = false

    /// Mở mic nếu chưa mở, rồi rót âm thanh vào `request`. Trả về lỗi nếu có.
    func feed(_ request: SFSpeechAudioBufferRecognitionRequest) async -> String? {
        #if targetEnvironment(simulator)
        return "Máy giả lập không dùng được mic." // dịch vụ âm thanh của nó treo rồi làm văng app khi Mac không có mic thật
        #else
        await withCheckedContinuation { c in queue.async { c.resume(returning: self.open(request)) } }
        #endif
    }
    func close() {
        queue.async { [self] in
            guard active else { return }
            active = false
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
    private func open(_ request: SFSpeechAudioBufferRecognitionRequest) -> String? {
        do {
            if !active {
                let s = AVAudioSession.sharedInstance()
                try s.setCategory(.record, mode: .measurement, options: .duckOthers)
                try s.setActive(true, options: .notifyOthersOnDeactivation)
                active = true
            }
            let node = engine.inputNode, format = node.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { return "Không tìm thấy mic." }
            node.removeTap(onBus: 0)
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { b, _ in request.append(b) }
            if !engine.isRunning { engine.prepare(); try engine.start() }
            return nil
        } catch { return "Không bật được mic: \(error.localizedDescription)" }
    }
}

/// Nghe qua mic của iPhone và chuyển thành chữ. Nhận dạng ngay trên máy nếu ngôn ngữ đó hỗ trợ, nếu không thì qua máy chủ của Apple.
@MainActor @Observable
final class Dictation {
    private(set) var listening = false
    private(set) var error: String?
    private(set) var onDevice = false
    var text = DictationText()

    @ObservationIgnored private let mic = Microphone()
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    /// Mỗi lượt một số, để kết quả đến muộn của lượt cũ bị bỏ qua.
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var startedAt = Date.distantPast
    @ObservationIgnored private var quickFailures = 0

    func start(locale: String) async {
        stop()
        error = nil
        guard await Self.speechAllowed() else { return error = "Chưa cho phép nhận dạng giọng nói. Mở Cài đặt của iPhone, chọn NN Deck để bật." }
        guard await AVAudioApplication.requestRecordPermission() else { return error = "Chưa cho phép dùng mic. Mở Cài đặt của iPhone, chọn NN Deck để bật." }
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: locale)), r.isAvailable else { return error = "Hiện chưa nhận dạng được ngôn ngữ này. Kiểm tra mạng rồi thử lại." }
        recognizer = r
        onDevice = r.supportsOnDeviceRecognition
        guard !Task.isCancelled else { return }
        listening = true
        quickFailures = 0
        await begin()
    }

    func stop() {
        round += 1
        mic.close()
        request?.endAudio()
        task?.cancel()
        request = nil; task = nil
        text.commit()
        listening = false
    }

    private func begin() async {
        guard let recognizer else { return }
        round += 1
        let mine = round
        startedAt = Date()
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.addsPunctuation = true
        r.requiresOnDeviceRecognition = onDevice
        request = r
        let problem = await mic.feed(r)
        guard mine == round else { return } // đã bấm Dừng trong lúc mic đang mở
        if let problem { stop(); return error = problem }
        task = Self.recognize(recognizer, r) { [weak self] new, ended, final, failure in
            Task { @MainActor in self?.received(mine, new, ended, final, failure) }
        }
    }

    private func received(_ from: Int, _ new: String?, _ ended: Bool, _ final: Bool, _ failure: String?) {
        guard from == round, listening else { return }
        if let new { text.update(new, utteranceEnded: ended) }
        guard final || failure != nil else { return }
        // Hết lượt (Apple giới hạn thời lượng mỗi lượt) hoặc im lặng lâu: chốt chữ và nghe tiếp.
        text.commit()
        quickFailures = failure != nil && Date().timeIntervalSince(startedAt) < 2 ? quickFailures + 1 : 0
        if quickFailures >= 3 { stop(); error = "Nhận dạng giọng nói bị lỗi: \(failure ?? "")"; return }
        Task { await begin() }
    }

    // Các hàm dưới chạy callback ở luồng nền nên không được gắn với main actor.

    nonisolated private static func speechAllowed() async -> Bool {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }
    nonisolated private static func recognize(_ s: SFSpeechRecognizer, _ r: SFSpeechAudioBufferRecognitionRequest,
                                              _ on: @escaping @Sendable (String?, Bool, Bool, String?) -> Void) -> SFSpeechRecognitionTask {
        s.recognitionTask(with: r) { res, err in
            on(res?.bestTranscription.formattedString, res?.speechRecognitionMetadata != nil, res?.isFinal ?? false, err?.localizedDescription)
        }
    }
}
