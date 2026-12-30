import AVFoundation
import Speech

/// Mic và loa trong cùng một bộ máy âm thanh, để iPhone tự khử tiếng của chính trợ lý và người dùng chen lời được.
final class VoiceAudio: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nndeck.voice")
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private let synth = AVSpeechSynthesizer()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var active = false
    /// Tăng mỗi lần ngắt lời, để âm thanh của câu cũ không còn được phát.
    private var epoch = 0

    static let available: Bool = {
        #if targetEnvironment(simulator)
        false
        #else
        true
        #endif
    }()

    func start() async -> String? {
        await withCheckedContinuation { c in queue.async { c.resume(returning: self.open()) } }
    }
    private func open() -> String? {
        guard !active else { return nil }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try s.setActive(true)
            engine = AVAudioEngine(); player = AVAudioPlayerNode()
            try engine.inputNode.setVoiceProcessingEnabled(true)
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            let f = engine.inputNode.outputFormat(forBus: 0)
            guard f.sampleRate > 0, f.channelCount > 0 else { return "Không tìm thấy mic." }
            engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: f) { [weak self] b, _ in
                guard let self else { return }
                self.lock.lock(); let r = self.request; self.lock.unlock()
                r?.append(b)
            }
            engine.prepare()
            try engine.start()
            player.play()
            active = true
            return nil
        } catch {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return "Không mở được mic: \(error.localizedDescription)"
        }
    }
    func stop() {
        listen(to: nil)
        queue.async { [self] in
            guard active else { return }
            active = false; epoch += 1
            synth.stopSpeaking(at: .immediate)
            player.stop(); engine.inputNode.removeTap(onBus: 0); engine.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
    func listen(to r: SFSpeechAudioBufferRecognitionRequest?) { lock.lock(); request = r; lock.unlock() }

    /// Dừng nói ngay lập tức.
    func hush() {
        queue.async { [self] in
            epoch += 1
            synth.stopSpeaking(at: .immediate)
            if active { player.stop(); player.play() }
        }
    }

    /// Đọc một câu; `done` được gọi khi câu đã phát xong ra loa. Câu bị ngắt thì không gọi.
    func say(_ text: String, voice: AVSpeechSynthesisVoice?, done: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            guard active else { return done() }
            let mine = epoch, u = AVSpeechUtterance(string: text)
            u.voice = voice
            u.rate = 0.52
            var converter: AVAudioConverter?, finished = false
            synth.write(u) { [weak self] buffer in
                guard let self else { return }
                self.queue.async {
                    guard mine == self.epoch, self.active, !finished else { return }
                    guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { // bộ đệm rỗng báo hết câu
                        finished = true
                        let tail = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: 1200)!
                        tail.frameLength = 1200
                        self.player.scheduleBuffer(tail, completionCallbackType: .dataPlayedBack) { _ in self.queue.async { if mine == self.epoch { done() } } }
                        return
                    }
                    if converter == nil { converter = AVAudioConverter(from: pcm.format, to: self.format) }
                    let size = AVAudioFrameCount(Double(pcm.frameLength) * self.format.sampleRate / pcm.format.sampleRate) + 64
                    guard let converter, let out = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: size) else { return }
                    var given = false
                    converter.convert(to: out, error: nil) { _, status in
                        if given { status.pointee = .noDataNow; return nil }
                        given = true; status.pointee = .haveData; return pcm
                    }
                    if out.frameLength > 0 { self.player.scheduleBuffer(out) }
                }
            }
        }
    }

    /// Giọng tiếng Việt tốt nhất đã tải về iPhone.
    static func voice() -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "vi-VN" }.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "vi-VN")
    }
}
