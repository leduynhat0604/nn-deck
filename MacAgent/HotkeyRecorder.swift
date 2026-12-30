import AppKit
import NNDeckKit
import SwiftUI

/// Bảng nổi trên Mac, ghi lại tổ hợp phím tiếp theo mà người dùng bấm trên bàn phím thật.
@MainActor
final class HotkeyRecorder {
    private final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }

    private var panel: NSPanel?
    private var monitor: Any?
    private var done: CheckedContinuation<Hotkey?, Never>?
    private var previous: NSRunningApplication?
    private var timeout: Task<Void, Never>?

    func record() async -> Hotkey? {
        finish(nil)
        previous = NSWorkspace.shared.frontmostApplication
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 170), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                         backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.level = .floating
        p.contentView = NSHostingView(rootView: RecorderView { [weak self] in self?.finish(nil) })
        p.center()
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        panel = p
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.finish(Self.hotkey(e)) }
            return nil
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { self?.finish(nil) }
        }
        return await withCheckedContinuation { done = $0 }
    }

    func cancel() { finish(nil) }

    private func finish(_ h: Hotkey?) {
        timeout?.cancel()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.close()
        panel = nil
        previous?.activate()
        previous = nil
        done?.resume(returning: h)
        done = nil
    }

    static func hotkey(_ e: NSEvent) -> Hotkey? {
        var m: Modifiers = []
        if e.modifierFlags.contains(.command) { m.insert(.command) }
        if e.modifierFlags.contains(.shift) { m.insert(.shift) }
        if e.modifierFlags.contains(.option) { m.insert(.option) }
        if e.modifierFlags.contains(.control) { m.insert(.control) }
        let special = KeyTable.entry(code: e.keyCode).flatMap { $0.isCharacter ? nil : $0.name }
        let char = e.characters(byApplyingModifiers: [])?.lowercased()
        guard let name = special ?? char.flatMap({ KeyTable.entry($0)?.name }) ?? KeyTable.entry(code: e.keyCode)?.name else { return nil }
        return Hotkey(name, m)
    }
}

private struct RecorderView: View {
    let cancel: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "keyboard").font(.system(size: 34, weight: .light)).foregroundStyle(.tint)
            Text("Bấm tổ hợp phím cần ghi").font(.headline)
            Text("Phím do macOS giữ riêng (như ⌘Tab) không ghi được ở đây, hãy chọn thủ công trên iPhone.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Huỷ", action: cancel).controlSize(.small)
        }
        .padding(20).frame(width: 380, height: 170)
    }
}
