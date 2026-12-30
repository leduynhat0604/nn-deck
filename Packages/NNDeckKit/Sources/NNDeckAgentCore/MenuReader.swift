import AppKit
import NNDeckKit

/// Đọc phím tắt thật từ thanh menu của ứng dụng đang ở phía trước, và bấm đúng mục menu đó.
public final class MenuReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nndeck.menu", qos: .userInitiated)
    public init() {}

    @MainActor private static func front() -> NSRunningApplication? {
        NSWorkspace.shared.frontmostApplication.flatMap { $0.activationPolicy == .regular ? $0 : nil }
    }

    @MainActor public func read() async -> AppMenu? {
        guard let app = Self.front(), let id = app.bundleIdentifier else { return nil }
        let pid = app.processIdentifier, name = app.localizedName ?? id, path = app.bundleURL?.path ?? ""
        guard AXIsProcessTrusted() else { return AppMenu(bundleID: id, name: name, path: path, items: [], problem: "Mac chưa cấp quyền Accessibility cho NN Deck.") }
        let items = await withCheckedContinuation { c in queue.async { c.resume(returning: Self.scan(pid)) } }
        return AppMenu(bundleID: id, name: name, path: path, items: items)
    }

    /// Bấm mục menu theo đường dẫn tên. Trả về lý do nếu không bấm được.
    @MainActor public func press(_ item: MenuItem, in bundleID: String) async -> String? {
        guard AXIsProcessTrusted() else { return "Mac chưa cấp quyền Accessibility cho NN Deck." }
        guard let app = Self.front(), app.bundleIdentifier == bundleID else { return "Ứng dụng phía trước đã đổi. Danh sách được tải lại." }
        let pid = app.processIdentifier
        return await withCheckedContinuation { c in queue.async { c.resume(returning: Self.press(pid, item.path)) } }
    }

    private static func bar(_ pid: pid_t) -> AXUIElement? {
        let a = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(a, 1)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(a, kAXMenuBarAttribute as CFString, &v) == .success, let v else { return nil }
        return (v as! AXUIElement)
    }
    private static func value(_ e: AXUIElement, _ k: String) -> Any? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil
    }
    private static func children(_ e: AXUIElement) -> [AXUIElement] { value(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    private static func title(_ e: AXUIElement) -> String { (value(e, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespaces) }

    static func scan(_ pid: pid_t) -> [MenuItem] {
        guard let bar = bar(pid) else { return [] }
        let end = Date().addingTimeInterval(6)
        var out: [MenuItem] = []
        func visit(_ menu: AXUIElement, _ path: [String]) {
            guard path.count < 4, Date() < end, out.count < 600 else { return }
            for i in children(menu) {
                let t = title(i)
                guard !t.isEmpty else { continue }
                if let sub = children(i).first { visit(sub, path + [t]); continue }
                guard let h = hotkey(i) else { continue }
                out.append(MenuItem(path: path + [t], hotkey: h, enabled: value(i, kAXEnabledAttribute) as? Bool ?? true))
            }
        }
        for (n, top) in children(bar).enumerated() where n > 0 { // 0 là menu Apple
            if let m = children(top).first { visit(m, [title(top)]) }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    private static func hotkey(_ i: AXUIElement) -> Hotkey? {
        let ch = value(i, kAXMenuItemCmdCharAttribute) as? String ?? "", code = value(i, kAXMenuItemCmdVirtualKeyAttribute) as? Int
        var key: String?
        if let c = ch.lowercased().first, c.isASCII, !c.isWhitespace, c.asciiValue! > 32, c.asciiValue! < 127, KeyTable.entry(String(c)) != nil { key = String(c) }
        else if let code, code > 0 || !ch.isEmpty, let e = KeyTable.entry(code: UInt16(truncatingIfNeeded: code)) { key = e.name }
        guard let key else { return nil }
        let m = value(i, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0
        var mods: Modifiers = m & 8 == 0 ? .command : []
        if m & 1 != 0 { mods.insert(.shift) }
        if m & 2 != 0 { mods.insert(.option) }
        if m & 4 != 0 { mods.insert(.control) }
        return Hotkey(key, mods)
    }

    private static func press(_ pid: pid_t, _ path: [String]) -> String? {
        guard path.count > 1, let bar = bar(pid) else { return "Không đọc được menu." }
        var list = children(bar), found: AXUIElement?
        for (n, t) in path.enumerated() {
            guard let e = list.first(where: { title($0) == t }) else { return "Menu đã đổi, không còn mục “\(path.last!)”." }
            found = e
            if n < path.count - 1 { list = children(e).first.map(children) ?? [] }
        }
        guard let e = found else { return "Không tìm thấy mục menu." }
        guard value(e, kAXEnabledAttribute) as? Bool ?? true else { return "“\(path.last!)” đang mờ, chưa dùng được lúc này." }
        let r = AXUIElementPerformAction(e, kAXPressAction as CFString)
        // Mục menu mở hộp thoại thường trả lời muộn; lệnh vẫn đã tới nơi.
        return r == .success || r == .cannotComplete ? nil : "Ứng dụng từ chối lệnh menu (\(r.rawValue))."
    }
}
