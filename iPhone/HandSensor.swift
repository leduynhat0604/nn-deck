@preconcurrency import AVFoundation
import NNDeckKit
import UIKit

/// Báo khi có tay lại gần trong lúc nghỉ. Cảm biến gần chỉ nhận trong vài cm và thường chỉ chạy khi máy dọc;
/// camera trước (người dùng tự bật) nhận từ xa hơn và ở mọi chiều.
@MainActor
final class HandSensor {
    private var camera: HandCamera?
    private var observer: NSObjectProtocol?
    private var near: (() -> Void)?

    func start(camera useCamera: Bool, near: @escaping () -> Void) {
        stop()
        self.near = near
        let d = UIDevice.current
        d.isProximityMonitoringEnabled = true
        observer = NotificationCenter.default.addObserver(forName: UIDevice.proximityStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if UIDevice.current.proximityState { self?.near?() } }
        }
        if useCamera, AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            let c = HandCamera { [weak self] in Task { @MainActor in self?.near?() } }
            camera = c
            c.start()
        }
    }
    func settle() { camera?.settle() }
    func stop() {
        near = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        UIDevice.current.isProximityMonitoringEnabled = false
        camera?.stop(); camera = nil
    }
}

/// Khung hình chỉ được rút thành 16 × 12 số độ sáng ngay trong bộ nhớ; không lưu, không gửi đi đâu.
private final class HandCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession(), queue = DispatchQueue(label: "nndeck.hand", qos: .utility)
    private var approach = HandApproach(), fired = false // chỉ dùng trên queue
    private let near: @Sendable () -> Void
    init(near: @escaping @Sendable () -> Void) { self.near = near }

    func start() {
        queue.async { [self] in
            guard let d = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front), let i = try? AVCaptureDeviceInput(device: d) else { return }
            session.beginConfiguration()
            session.automaticallyConfiguresApplicationAudioSession = false
            if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
            let o = AVCaptureVideoDataOutput()
            o.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            o.alwaysDiscardsLateVideoFrames = true
            o.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(i), session.canAddOutput(o) else { session.commitConfiguration(); return }
            session.addInput(i); session.addOutput(o)
            session.commitConfiguration()
            // Mười khung một giây là đủ nhanh cho bàn tay và đỡ tốn pin.
            let want = 10.0, r = d.activeFormat.videoSupportedFrameRateRanges
            if let low = r.map(\.minFrameRate).min(), (try? d.lockForConfiguration()) != nil {
                let t = CMTime(value: 1, timescale: CMTimeScale(max(want, low.rounded(.up))))
                d.activeVideoMinFrameDuration = t; d.activeVideoMaxFrameDuration = t
                d.unlockForConfiguration()
            }
            session.startRunning()
        }
    }
    func settle() { queue.async { self.approach.settle() } }
    func stop() { queue.async { self.fired = true; if self.session.isRunning { self.session.stopRunning() } } }

    func captureOutput(_ o: AVCaptureOutput, didOutput b: CMSampleBuffer, from c: AVCaptureConnection) {
        guard !fired, let p = CMSampleBufferGetImageBuffer(b) else { return }
        CVPixelBufferLockBaseAddress(p, .readOnly); defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(p, 0)?.assumingMemoryBound(to: UInt8.self) else { return }
        let w = CVPixelBufferGetWidthOfPlane(p, 0), h = CVPixelBufferGetHeightOfPlane(p, 0), row = CVPixelBufferGetBytesPerRowOfPlane(p, 0)
        let cols = 16, rows = 12, cw = w / cols, ch = h / rows
        guard cw > 0, ch > 0 else { return }
        var cells = [Float](repeating: 0, count: cols * rows)
        for y in 0..<rows { for x in 0..<cols {
            var sum = 0, n = 0
            for j in stride(from: y * ch, to: (y + 1) * ch, by: 4) { for i in stride(from: x * cw, to: (x + 1) * cw, by: 4) { sum += Int(base[j * row + i]); n += 1 } }
            cells[y * cols + x] = Float(sum) / Float(max(n, 1)) / 255
        } }
        if approach.feed(cells) { fired = true; near() }
    }
}
