import AppKit
import CoreAudio
import AudioToolbox
import CoreMIDI
import NNDeckKit

/// Âm lượng của thiết bị phát mặc định.
enum SystemAudio {
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static var device: AudioObjectID? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice), id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }
    private static func settable(_ d: AudioObjectID, _ a: inout AudioObjectPropertyAddress) -> Bool {
        var ok = DarwinBoolean(false)
        return AudioObjectHasProperty(d, &a) && AudioObjectIsPropertySettable(d, &a, &ok) == noErr && ok.boolValue
    }
    static var volume: Float? {
        get {
            guard let d = device else { return nil }
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            var v = Float32(0), size = UInt32(4)
            guard settable(d, &a), AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == noErr else { return nil }
            return v
        }
        set {
            guard let d = device, var v = newValue.map({ min(max($0, 0), 1) }) else { return }
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v)
        }
    }
    static var muted: Bool? {
        get {
            guard let d = device else { return nil }
            var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput), v = UInt32(0), size = UInt32(4)
            guard settable(d, &a), AudioObjectGetPropertyData(d, &a, 0, nil, &size, &v) == noErr else { return nil }
            return v != 0
        }
        set {
            guard let d = device, let newValue else { return }
            var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput), v = UInt32(newValue ? 1 : 0)
            AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v)
        }
    }
}

/// Cổng MIDI ảo “NN Deck”, ứng dụng khác nhìn thấy như một thiết bị MIDI.
@MainActor
final class MIDIOut {
    private var client = MIDIClientRef(), endpoint = MIDIEndpointRef()

    private func open() throws {
        guard endpoint == 0 else { return }
        guard MIDIClientCreate("NN Deck" as CFString, nil, nil, &client) == noErr,
              MIDISourceCreateWithProtocol(client, "NN Deck" as CFString, ._1_0, &endpoint) == noErr else {
            throw AgentError("Không tạo được cổng MIDI.")
        }
    }
    private func send(_ status: UInt8, _ d1: Int, _ d2: Int) {
        let word = UInt32(0x20) << 24 | UInt32(status) << 16 | UInt32(d1 & 0x7f) << 8 | UInt32(d2 & 0x7f)
        var list = MIDIEventList()
        let p = MIDIEventListInit(&list, ._1_0)
        _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, p, 0, 1, [word])
        MIDIReceivedEventList(endpoint, &list)
    }
    func perform(_ m: MIDIAction) async throws {
        try open()
        let ch = UInt8(m.channel.clamped(to: 1...16) - 1)
        switch m.kind {
        case .note:
            send(0x90 | ch, m.number, m.value)
            try? await Task.sleep(for: .milliseconds(80))
            send(0x80 | ch, m.number, 0)
        case .controlChange: send(0xB0 | ch, m.number, m.value)
        case .programChange: send(0xC0 | ch, m.number, 0)
        }
    }
}

enum ProcessRunner {
    struct Result { var status: Int32; var output: String }

    /// Chạy tiến trình ngoài main thread, có giới hạn thời gian và dung lượng đầu ra.
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 30) async throws -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let buffer = OutputBuffer()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { buffer.append(d) }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Result, Error>) in
                p.terminationHandler = { p in
                    // Chờ ngắn để đọc nốt phần đầu ra còn trong ống.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) {
                        pipe.fileHandleForReading.readabilityHandler = nil
                        if p.terminationReason == .uncaughtSignal {
                            c.resume(throwing: AgentError("Lệnh bị dừng (quá \(Int(timeout)) giây hoặc đã huỷ)."))
                        } else {
                            c.resume(returning: Result(status: p.terminationStatus, output: buffer.string))
                        }
                    }
                }
                do { try p.run() } catch { p.terminationHandler = nil; return c.resume(throwing: error) }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
            }
        } onCancel: { if p.isRunning { p.terminate() } }
    }

    private final class OutputBuffer: @unchecked Sendable {
        private var d = Data()
        private let lock = NSLock()
        func append(_ x: Data) { lock.withLock { if d.count < 200_000 { d.append(x) } } }
        var string: String { lock.withLock { String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } }
    }
}

/// Bấm mục trong thanh menu qua Accessibility.
@MainActor
enum MenuClicker {
    private static func children(_ e: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v)
        return v as? [AXUIElement] ?? []
    }
    private static func string(_ e: AXUIElement, _ a: String) -> String {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(e, a as CFString, &v)
        return v as? String ?? ""
    }
    private static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func click(_ path: [String], in app: NSRunningApplication) throws {
        guard AXIsProcessTrusted() else { throw KeySender.notTrusted }
        let names = path.map(clean).filter { !$0.isEmpty }
        guard names.count >= 2 else { throw AgentError("Đường dẫn menu cần ít nhất 2 cấp, ví dụ File > Export.") }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 3)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXMenuBarAttribute as CFString, &bar) == .success, let bar else {
            throw AgentError("Không đọc được menu của \(app.localizedName ?? "ứng dụng").")
        }
        var level = children(bar as! AXUIElement)
        for (i, name) in names.enumerated() {
            guard let item = level.first(where: { clean(string($0, kAXTitleAttribute)) == name }) else {
                throw AgentError("Không thấy menu “\(path[min(i, path.count - 1)])” trong \(app.localizedName ?? "ứng dụng").")
            }
            if i == names.count - 1 {
                var enabled: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXEnabledAttribute as CFString, &enabled)
                guard enabled as? Bool != false else { throw AgentError("Menu “\(path.last!)” đang bị mờ, không bấm được.") }
                let r = AXUIElementPerformAction(item, kAXPressAction as CFString)
                // cannotComplete thường xảy ra khi menu mở hộp thoại, lệnh vẫn đã chạy.
                guard r == .success || r == .cannotComplete else { throw AgentError("Không bấm được menu “\(path.last!)”.") }
                return
            }
            level = children(item).flatMap(children)
        }
    }
}

@MainActor
public enum AppCatalog {
    /// Khớp chính xác hoặc khớp theo tiền tố, vì Adobe thêm số phiên bản vào bundle ID.
    static func matches(_ id: String?, _ wanted: String) -> Bool {
        guard let id = id?.lowercased(), !wanted.isEmpty else { return false }
        let w = wanted.lowercased()
        return id == w || id.hasPrefix(w + ".")
    }

    static func running(_ bundleID: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { matches($0.bundleIdentifier, bundleID) && $0.activationPolicy != .prohibited }
    }

    static func url(_ bundleID: String) -> URL? {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { return u }
        return scan().first { matches($0.bundleID, bundleID) }.map { URL(fileURLWithPath: $0.path) }
    }

    public static func list() -> [AppInfo] {
        var running: [String: NSRunningApplication] = [:]
        for r in NSWorkspace.shared.runningApplications {
            guard let p = r.bundleURL?.resolvingSymlinksInPath().path else { continue }
            if running[p] == nil || r.activationPolicy == .regular { running[p] = r }
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        func mark(_ a: AppInfo, _ r: NSRunningApplication?) -> AppInfo {
            var a = a
            a.running = r != nil
            a.inDock = r.map { $0.activationPolicy == .regular } ?? false
            a.front = r != nil && r!.processIdentifier == front
            return a
        }
        var out = scan().map { mark($0, running.removeValue(forKey: URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path)) }
        // Ứng dụng đang hiện trên Dock nhưng nằm ngoài các thư mục quen thuộc.
        out += running.filter { $0.value.activationPolicy == .regular && $0.key.hasSuffix(".app") }.map { p, r in
            mark(AppInfo(bundleID: r.bundleIdentifier ?? "", name: r.localizedName ?? URL(fileURLWithPath: p).deletingPathExtension().lastPathComponent, path: p, running: true), r)
        }
        return out
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static var cache: (Date, [AppInfo])?

    private static func scan() -> [AppInfo] {
        if let (t, l) = cache, Date().timeIntervalSince(t) < 30 { return l }
        let fm = FileManager.default
        var out: [String: AppInfo] = [:]
        func visit(_ dir: URL, _ depth: Int) {
            for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] {
                if u.pathExtension == "app" {
                    guard let b = Bundle(url: u), let id = b.bundleIdentifier else { continue }
                    let name = fm.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "")
                    var a = AppInfo(bundleID: id, name: name, path: u.path, running: false)
                    if let m = NSMetadataItem(url: u) {
                        a.uses = m.value(forAttribute: "kMDItemUseCount") as? Int
                        a.lastUsed = (m.value(forAttribute: "kMDItemLastUsedDate") as? Date)?.timeIntervalSince1970
                    }
                    out[u.path] = a
                } else if depth > 0, u.pathExtension.isEmpty, (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    visit(u, depth - 1)
                }
            }
        }
        visit(URL(fileURLWithPath: "/Applications"), 2)
        visit(URL(fileURLWithPath: "/System/Applications"), 1)
        visit(fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"), 1)
        visit(URL(fileURLWithPath: "/System/Library/CoreServices/Applications"), 0)
        out["/System/Library/CoreServices/Finder.app"] = AppInfo(bundleID: "com.apple.finder", name: "Finder", path: "/System/Library/CoreServices/Finder.app", running: false)
        let list = Array(out.values)
        cache = (Date(), list)
        return list
    }

    /// Biểu tượng ứng dụng dạng PNG 384 px. Chỉ nhận đường dẫn tới gói .app.
    public static func icon(path: String) -> Data? {
        guard path.hasSuffix(".app"), FileManager.default.fileExists(atPath: path) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: path), px = 384
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
