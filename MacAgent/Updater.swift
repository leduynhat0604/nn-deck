import AppKit
import Security

/// Nhận ra bản mới đã được chép đè vào chỗ của ứng dụng đang chạy, và khởi động lại sang bản đó.
@MainActor
final class Updater {
    private let bundle = Bundle.main.bundleURL
    private let executable = Bundle.main.executableURL
    private let requirement: SecRequirement?
    private let started: Date?
    private var last: Date?
    private var checked: (Date, Bool)?

    init() {
        started = Self.modified(executable)
        var me: SecCode?, still: SecStaticCode?, r: SecRequirement?
        if SecCodeCopySelf([], &me) == errSecSuccess, let me, SecCodeCopyStaticCode(me, [], &still) == errSecSuccess, let still {
            SecCodeCopyDesignatedRequirement(still, [], &r)
        }
        requirement = r
    }
    private static func modified(_ u: URL?) -> Date? {
        u.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.creationDate] as? Date }
            .flatMap { c in (try? FileManager.default.attributesOfItem(atPath: u!.path)[.modificationDate] as? Date).map { max(c, $0) } }
    }

    /// Có bản mới khi tệp đã đổi, đã chép xong (không đổi giữa hai lần xem) và cùng chữ ký với bản đang chạy.
    func ready() -> Bool {
        let now = Self.modified(executable)
        defer { last = now }
        guard let now, now != started, now == last else { return false }
        if let c = checked, c.0 == now { return c.1 }
        var code: SecStaticCode?
        let ok = SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess && code != nil && requirement != nil
            && SecStaticCodeCheckValidity(code!, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess
        checked = (now, ok)
        return ok
    }

    /// Đợi tiến trình này thoát hẳn rồi mới mở lại, và không giành cửa sổ của người dùng.
    func restart() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        let testing = ProcessInfo.processInfo.environment["NNDECK_HOME"] != nil // `open` không truyền biến môi trường
        p.arguments = ["-c", "n=0; while /bin/kill -0 \"$1\" 2>/dev/null && [ $n -lt 100 ]; do /bin/sleep 0.1; n=$((n+1)); done; "
                       + (testing ? "exec \"$3\"" : "exec /usr/bin/open -g \"$2\" --args -quiet"),
                       "nndeck", "\(ProcessInfo.processInfo.processIdentifier)", bundle.path, executable?.path ?? ""]
        try p.run()
        NSApp.terminate(nil)
    }
}
