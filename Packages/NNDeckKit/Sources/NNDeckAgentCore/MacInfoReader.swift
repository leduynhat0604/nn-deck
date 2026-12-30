import NNDeckKit
import Foundation

/// Số liệu thật của Mac và lưu lượng mà Claude, Codex tự ghi trên máy. Không đọc mật khẩu, token hay nội dung trò chuyện.
public final class MacInfoReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nndeck.info", qos: .utility)
    private var ticks: (busy: Double, total: Double)?
    private var usage: (Date, [UsageLimit])?
    private lazy var sensors = ChipSensors()
    private let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home }

    public func read() async -> MacInfo {
        await withCheckedContinuation { c in
            queue.async { [self] in
                if usage == nil || Date().timeIntervalSince(usage!.0) > 20 { usage = (Date(), Self.claude(home) + Self.codex(home)) }
                c.resume(returning: MacInfo(chipTemperature: sensors?.temperature(), cpuPercent: cpu(), memoryPercent: Self.memory(), usage: usage!.1))
            }
        }
    }

    /// Claude ghi phần trăm đã dùng vào tệp này mỗi khi nó cập nhật bảng lưu lượng.
    static func claude(_ home: URL) -> [UsageLimit] {
        struct File: Decodable { struct Sample: Decodable { var t: Double; var u: [String: Double] }; var samples: [Sample] }
        let f = home.appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json")
        guard let d = try? Data(contentsOf: f), let s = (try? JSONDecoder().decode(File.self, from: d))?.samples.max(by: { $0.t < $1.t }) else { return [] }
        return [("fh", 300), ("sd", 10080)].compactMap { k, m in
            s.u[k].map { UsageLimit(service: "Claude", windowMinutes: m, usedPercent: $0, resetsAt: nil, measuredAt: s.t / 1000) }
        }
    }

    /// Codex ghi hạn mức vào nhật ký phiên. Chỉ lấy đoạn "rate_limits", lần ghi mới nhất có số.
    static func codex(_ home: URL) -> [UsageLimit] {
        let root = home.appendingPathComponent(".codex/sessions")
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return [] }
        var files: [(URL, Date)] = []
        for case let u as URL in e where u.pathExtension == "jsonl" {
            if let m = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate { files.append((u, m)) }
        }
        for (u, date) in files.sorted(by: { $0.1 > $1.1 }).prefix(8) {
            guard let h = try? FileHandle(forReadingFrom: u) else { continue }
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            try? h.seek(toOffset: size > 2_000_000 ? size - 2_000_000 : 0)
            guard let tail = try? h.readToEnd() else { continue }
            for line in tail.split(separator: 10).reversed() where line.range(of: Data("\"rate_limits\"".utf8)) != nil {
                guard let o = try? JSONSerialization.jsonObject(with: Data(line)), let r = find("rate_limits", in: o) as? [String: Any] else { continue }
                let out = ["primary", "secondary"].compactMap { k -> UsageLimit? in
                    guard let w = r[k] as? [String: Any], let p = w["used_percent"] as? Double, let m = w["window_minutes"] as? Int else { return nil }
                    return UsageLimit(service: "Codex", windowMinutes: m, usedPercent: p, resetsAt: w["resets_at"] as? Double, measuredAt: date.timeIntervalSince1970)
                }
                if !out.isEmpty { return out }
            }
        }
        return []
    }
    private static func find(_ key: String, in o: Any) -> Any? {
        guard let d = o as? [String: Any] else { return nil }
        if let v = d[key], !(v is NSNull) { return v }
        for v in d.values { if let r = find(key, in: v) { return r } }
        return nil
    }

    private func cpu() -> Double? {
        var info = host_cpu_load_info(), n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &n) } }
        guard ok == KERN_SUCCESS else { return nil }
        let t = info.cpu_ticks, busy = Double(t.0) + Double(t.1) + Double(t.3), total = busy + Double(t.2)
        defer { ticks = (busy, total) }
        guard let old = ticks, total > old.total else { return nil }
        return min(100, max(0, (busy - old.busy) / (total - old.total) * 100))
    }

    static func memory() -> Double? {
        var v = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) } }
        guard ok == KERN_SUCCESS else { return nil }
        let used = Double(v.internal_page_count) - Double(v.purgeable_count) + Double(v.wire_count) + Double(v.compressor_page_count)
        return min(100, used * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory) * 100)
    }
}

/// Cảm biến nhiệt của chip Apple. macOS không có API công khai cho việc này nên tìm hàm lúc chạy; không có thì trả về nil.
private final class ChipSensors {
    private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias Value = @convention(c) (AnyObject, Int32) -> Double
    private let client: AnyObject
    private let services: [AnyObject]
    private let event: Event, value: Value

    init?() {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let a = dlsym(h, "IOHIDEventSystemClientCreate"), let b = dlsym(h, "IOHIDEventSystemClientSetMatching"),
              let c = dlsym(h, "IOHIDEventSystemClientCopyServices"), let d = dlsym(h, "IOHIDServiceClientCopyProperty"),
              let e = dlsym(h, "IOHIDServiceClientCopyEvent"), let f = dlsym(h, "IOHIDEventGetFloatValue"),
              let cl = unsafeBitCast(a, to: (@convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?).self)(nil)?.takeRetainedValue() else { return nil }
        _ = unsafeBitCast(b, to: (@convention(c) (AnyObject, CFDictionary) -> Int32).self)(cl, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        let all = unsafeBitCast(c, to: (@convention(c) (AnyObject) -> Unmanaged<CFArray>?).self)(cl)?.takeRetainedValue() as? [AnyObject] ?? []
        let prop = unsafeBitCast(d, to: (@convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?).self)
        services = all.filter { (prop($0, "Product" as CFString)?.takeRetainedValue() as? String)?.contains("tdie") == true }
        guard !services.isEmpty else { return nil }
        client = cl; event = unsafeBitCast(e, to: Event.self); value = unsafeBitCast(f, to: Value.self)
    }

    /// Điểm nóng nhất trên chip, độ C.
    func temperature() -> Double? {
        services.compactMap { event($0, 15, 0, 0)?.takeRetainedValue() }.map { value($0, 15 << 16) }.filter { $0 > 0 && $0 < 130 }.max()
    }
}
