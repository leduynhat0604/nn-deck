import AppKit
import Carbon.HIToolbox
import NNDeckKit

/// Gửi phím và chữ bằng CGEvent. Cần quyền Accessibility.
@MainActor
final class KeySender {
    static let notTrusted = AgentError("Chưa cấp quyền Accessibility cho NN Deck trên Mac.")

    private let source = CGEventSource(stateID: .hidSystemState)
    private var layoutID = ""
    private var layoutMap: [String: (UInt16, Bool)] = [:]

    private func requireTrust() throws { guard AXIsProcessTrusted() else { throw Self.notTrusted } }

    // MARK: Bố cục bàn phím

    /// Ký tự -> (mã phím, có cần Shift) theo bố cục đang dùng, để ⌘[ hay ⌘= đúng cả trên bàn phím JIS.
    private func refreshLayout() {
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID),
              let dataPtr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return }
        let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
        let kind = UInt32(LMGetKbdType())
        guard "\(id)-\(kind)" != layoutID else { return }
        let data = Unmanaged<CFData>.fromOpaque(dataPtr).takeUnretainedValue() as Data
        var map: [String: (UInt16, Bool)] = [:]
        data.withUnsafeBytes { raw in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for shift in [false, true] {
                for code in UInt16(0)..<128 where !(65...92).contains(code) { // bỏ qua bàn phím số
                    var dead: UInt32 = 0, len = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let ok = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), shift ? UInt32(shiftKey >> 8) : 0, kind,
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &len, &chars)
                    guard ok == noErr, len == 1 else { continue }
                    let s = String(utf16CodeUnits: chars, count: 1)
                    if map[s] == nil { map[s] = (code, shift) }
                }
            }
        }
        layoutID = "\(id)-\(kind)"
        layoutMap = map
    }

    func resolve(_ h: Hotkey) throws -> (UInt16, CGEventFlags) {
        guard let e = KeyTable.entry(h.key) else { throw AgentError("Phím “\(h.key)” không hợp lệ.") }
        var code = e.code, m = h.modifiers
        if e.isCharacter {
            refreshLayout()
            if let (c, shift) = layoutMap[e.name] { code = c; if shift { m.insert(.shift) } }
        }
        var f: CGEventFlags = []
        if m.contains(.command) { f.insert(.maskCommand) }
        if m.contains(.shift) { f.insert(.maskShift) }
        if m.contains(.option) { f.insert(.maskAlternate) }
        if m.contains(.control) { f.insert(.maskControl) }
        if m.contains(.fn) { f.insert(.maskSecondaryFn) }
        // Bàn phím thật luôn gắn các cờ này cho phím mũi tên và phím chức năng; một số ứng dụng kiểm tra chúng.
        if (123...126).contains(code) { f.insert(.maskNumericPad); f.insert(.maskSecondaryFn) }
        if ["home", "end", "pageup", "pagedown", "forwarddelete"].contains(e.name) || e.name.hasPrefix("f") && e.name.count > 1 {
            f.insert(.maskSecondaryFn)
        }
        return (code, f)
    }

    private func post(_ code: UInt16, _ down: Bool, _ flags: CGEventFlags) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
    }

    func tap(_ h: Hotkey) async throws {
        try requireTrust()
        let (code, flags) = try resolve(h)
        post(code, true, flags)
        try? await Task.sleep(for: .milliseconds(12))
        post(code, false, flags)
        try? await Task.sleep(for: .milliseconds(8))
    }

    func down(_ h: Hotkey) throws { try requireTrust(); let (c, f) = try resolve(h); post(c, true, f) }
    func up(_ h: Hotkey) { if let (c, f) = try? resolve(h) { post(c, false, f) } }

    // MARK: Gõ chữ

    /// Tạm chuyển khỏi bộ gõ tiếng Việt/Nhật khi gõ, nếu không bộ gõ sẽ biến đổi chữ được gửi tới.
    private func withPlainLayout(_ body: () async throws -> Void) async throws {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let t = TISGetInputSourceProperty(current, kTISPropertyInputSourceType),
              (Unmanaged<CFString>.fromOpaque(t).takeUnretainedValue() as String) != (kTISTypeKeyboardLayout as String),
              let plain = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return try await body()
        }
        TISSelectInputSource(plain)
        try? await Task.sleep(for: .milliseconds(120))
        defer { TISSelectInputSource(current) }
        try await body()
        try? await Task.sleep(for: .milliseconds(120))
    }

    func type(_ text: String) async throws {
        try requireTrust()
        let text = text.precomposedStringWithCanonicalMapping.replacingOccurrences(of: "\r\n", with: "\n")
        try await withPlainLayout {
            var chunk: [UniChar] = []
            @MainActor func flush() async {
                guard !chunk.isEmpty else { return }
                for down in [true, false] {
                    let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    e?.flags = []
                    e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                    e?.post(tap: .cghidEventTap)
                }
                chunk = []
                try? await Task.sleep(for: .milliseconds(9))
            }
            for ch in text {
                try Task.checkCancellation()
                if ch == "\n" || ch == "\t" {
                    await flush()
                    try await tap(Hotkey(ch == "\n" ? "return" : "tab"))
                    continue
                }
                let units = Array(String(ch).utf16)
                if chunk.count + units.count > 16 { await flush() }
                chunk += units
            }
            await flush()
        }
    }

    /// Dán chữ rồi trả lại nội dung clipboard cũ.
    func paste(_ text: String) async throws {
        try requireTrust()
        try await borrowClipboard(for: .milliseconds(350)) { $0.setString(text, forType: .string) }
    }

    /// Dán ảnh. Trình duyệt đọc ảnh lớn chậm hơn chữ nên chờ lâu hơn trước khi trả clipboard.
    func pasteImage(_ data: Data) async throws {
        try requireTrust()
        guard let png = Self.png(data) else { throw AgentError("Ảnh nhận được bị hỏng.") }
        try await borrowClipboard(for: .milliseconds(1500)) { $0.setData(png, forType: .png) }
    }

    static func png(_ data: Data) -> Data? {
        NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    }

    private func borrowClipboard(for time: Duration, _ fill: (NSPasteboard) -> Void) async throws {
        let pb = NSPasteboard.general
        let saved = (pb.pasteboardItems ?? []).map { item in
            item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { $0[$1] = item.data(forType: $1) }
        }
        pb.clearContents()
        fill(pb)
        let mine = pb.changeCount
        try await tap(Hotkey("v", .command))
        try? await Task.sleep(for: time)
        guard pb.changeCount == mine else { return }
        pb.clearContents()
        pb.writeObjects(saved.map { d in
            let i = NSPasteboardItem()
            d.forEach { i.setData($1, forType: $0) }
            return i
        })
    }

    // MARK: Phím media

    enum Media: Int { case volumeUp = 0, volumeDown = 1, mute = 7, play = 16, next = 17, previous = 18 }

    func media(_ key: Media) throws {
        try requireTrust()
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)), timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: key.rawValue << 16 | state << 8, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
