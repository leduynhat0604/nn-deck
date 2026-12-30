import AppKit
import CoreImage
import NNDeckKit
import ScreenCaptureKit

/// Truyền riêng cửa sổ Claude tới iPhone và nhận thao tác chạm. Không bao giờ quay màn hình hay ứng dụng khác.
@MainActor
public final class ClaudeScreen: NSObject {
    public static let bundleID = "com.anthropic.claudefordesktop"
    private var stream: SCStream?
    private var output: FrameOutput?
    private var windowID: CGWindowID = 0
    private var pid: pid_t = 0
    private var original: CGRect?
    private var generation = 0
    private var send: ((ScreenUpdate) -> Void)?
    private var pending: Data?
    private var waitingAck = false

    public override init() {}

    public func handle(_ c: ScreenCommand, focus: () async throws -> Void, send: @escaping (ScreenUpdate) -> Void) async {
        switch c {
        case .start(let fit): self.send = send; await start(fit: fit)
        case .stop: stop()
        case .received: waitingAck = false; flush()
        case .tap(let x, let y): await click(x, y, focus)
        case .scroll(let x, let y, let dy):
            guard let p = point(x, y) else { return }
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(max(-2000, min(2000, dy))), wheel2: 0, wheel3: 0)
            e?.location = p
            e?.postToPid(pid)
        case .escape:
            guard pid != 0, AXIsProcessTrusted() else { return }
            for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: down)?.postToPid(pid) }
        }
    }

    public func stop() {
        generation += 1
        stopStream()
        if let r = original { setFrame(r); original = nil }
        send = nil
    }
    private func stopStream() {
        if let s = stream { Task { try? await s.stopCapture() } }
        stream = nil; output = nil; pending = nil; waitingAck = false
    }

    private func start(fit: Bool) async {
        generation += 1
        let mine = generation
        stopStream()
        guard CGPreflightScreenCaptureAccess() else {
            // Bản chạy thử không được bật hộp thoại xin quyền lên màn hình người dùng.
            if ProcessInfo.processInfo.environment["NNDECK_HOME"] == nil { CGRequestScreenCaptureAccess() }
            send?(.unavailable("Mac chưa cho NN Deck xem màn hình. Trên Mac, mở Cài đặt hệ thống, Quyền riêng tư và bảo mật, Ghi màn hình, rồi bật NN Deck."))
            return
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first else {
            send?(.unavailable("Claude chưa mở trên Mac.")); return
        }
        pid = app.processIdentifier
        if fit, original == nil, let f = frame() {
            original = f
            setFrame(CGRect(x: f.minX, y: f.minY, width: 480, height: min(960, f.height)))
            try? await Task.sleep(for: .milliseconds(400))
        } else if !fit, let r = original {
            setFrame(r); original = nil
            try? await Task.sleep(for: .milliseconds(400))
        }
        do {
            let all = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard mine == generation else { return }
            guard let w = all.windows.filter({ $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 200 && $0.frame.height > 200 })
                .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else {
                send?(.unavailable("Không thấy cửa sổ Claude. Nó có thể đang thu nhỏ hoặc nằm ở màn hình khác.")); return
            }
            windowID = w.windowID
            let c = SCStreamConfiguration(), k = min(2, 1800 / max(w.frame.width, w.frame.height))
            c.width = Int(w.frame.width * k); c.height = Int(w.frame.height * k)
            c.minimumFrameInterval = CMTime(value: 1, timescale: 8)
            c.showsCursor = false
            let o = FrameOutput { [weak self] d in Task { @MainActor in guard let self, self.generation == mine else { return }; self.pending = d; self.flush() } }
            let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: c, delegate: nil)
            try s.addStreamOutput(o, type: .screen, sampleHandlerQueue: DispatchQueue(label: "nndeck.screen", qos: .userInitiated))
            try await s.startCapture()
            guard mine == generation else { try? await s.stopCapture(); return }
            stream = s; output = o
        } catch { if mine == generation { send?(.unavailable("Không xem được cửa sổ Claude: \(error.localizedDescription)")) } }
    }

    /// Chỉ gửi hình mới khi iPhone đã nhận hình trước, để hình không dồn lại làm chậm nút bấm.
    private func flush() {
        guard !waitingAck, let d = pending else { return }
        pending = nil; waitingAck = true
        send?(.frame(d))
    }

    private func point(_ x: Double, _ y: Double) -> CGPoint? {
        guard windowID != 0, AXIsProcessTrusted(), (0...1).contains(x), (0...1).contains(y),
              let l = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]], let b = l.first?[kCGWindowBounds as String] as? NSDictionary,
              l.first?[kCGWindowOwnerPID as String] as? pid_t == pid, let r = CGRect(dictionaryRepresentation: b) else { return nil }
        return CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y)
    }

    private func click(_ x: Double, _ y: Double, _ focus: () async throws -> Void) async {
        guard point(x, y) != nil, (try? await focus()) != nil, let p = point(x, y) else { return }
        let old = CGEvent(source: nil)?.location
        for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(25))
        }
        if let old { CGWarpMouseCursorPosition(old) }
    }

    // MARK: Khổ cửa sổ

    private func axWindow() -> AXUIElement? {
        let a = AXUIElementCreateApplication(pid)
        var v: CFTypeRef?
        for k in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if AXUIElementCopyAttributeValue(a, k as CFString, &v) == .success, let v { return (v as! AXUIElement) }
        }
        return nil
    }
    private func frame() -> CGRect? {
        guard let w = axWindow() else { return nil }
        var p: CFTypeRef?, s: CFTypeRef?, o = CGPoint.zero, z = CGSize.zero
        guard AXUIElementCopyAttributeValue(w, kAXPositionAttribute as CFString, &p) == .success, AXUIElementCopyAttributeValue(w, kAXSizeAttribute as CFString, &s) == .success,
              AXValueGetValue(p as! AXValue, .cgPoint, &o), AXValueGetValue(s as! AXValue, .cgSize, &z) else { return nil }
        return CGRect(origin: o, size: z)
    }
    private func setFrame(_ r: CGRect) {
        guard let w = axWindow() else { return }
        var o = r.origin, z = r.size
        if let v = AXValueCreate(.cgSize, &z) { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, v) }
        if let v = AXValueCreate(.cgPoint, &o) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, v) }
    }
}

private final class FrameOutput: NSObject, SCStreamOutput {
    private let on: @Sendable (Data) -> Void
    private let ci = CIContext()
    init(_ f: @escaping @Sendable (Data) -> Void) { on = f }
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let px = b.imageBuffer, let a = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              (a[.status] as? Int) == SCFrameStatus.complete.rawValue else { return }
        let q = [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.55]
        if let d = ci.jpegRepresentation(of: CIImage(cvPixelBuffer: px), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: q) { on(d) }
    }
}
