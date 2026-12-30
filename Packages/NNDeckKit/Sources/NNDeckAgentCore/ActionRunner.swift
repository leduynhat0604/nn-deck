import NNDeckKit
import Foundation

/// Nơi action chạm tới hệ thống thật. Tách riêng để kiểm thử bộ máy mà không gõ phím lên máy.
@MainActor
public protocol ActionPerforming: AnyObject {
    func perform(_ action: DeckAction, context: ActionContext) async throws
    /// Đưa ứng dụng gắn với profile lên trước.
    func focus(bundleID: String) async throws
    func holdDown(_ hotkey: Hotkey) throws
    func release(_ hotkey: Hotkey)
    func pasteImage(_ data: Data) async throws
}

public struct ActionContext {
    public var confirmed: Bool
    public var waitingForApproval: @MainActor (Bool) -> Void
    public var navigate: @MainActor (Navigation) -> Void
    public init(confirmed: Bool = false, waitingForApproval: @escaping @MainActor (Bool) -> Void = { _ in },
                navigate: @escaping @MainActor (Navigation) -> Void = { _ in }) {
        self.confirmed = confirmed
        self.waitingForApproval = waitingForApproval
        self.navigate = navigate
    }
}

/// Khoá công bằng theo thứ tự đến: hai chuỗi chạy song song không gõ xen vào nhau giữa chừng một bước.
@MainActor
final class FIFOLock {
    private var held = false
    private var queue: [CheckedContinuation<Void, Never>] = []

    func run<T>(_ body: () async throws -> T) async rethrows -> T {
        if held { await withCheckedContinuation { queue.append($0) } } else { held = true }
        defer { if queue.isEmpty { held = false } else { queue.removeFirst().resume() } }
        return try await body()
    }
}

@MainActor
public final class ActionRunner {
    public static let maxConcurrent = 12

    private let performer: ActionPerforming
    private let input = FIFOLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// Hàng đợi cho nút một bước, giữ đúng thứ tự bấm khi bấm rất nhanh.
    private var tail: Task<Void, Never>?

    public init(performer: ActionPerforming) { self.performer = performer }

    public var activeCount: Int { tasks.count }
    public func isRunning(_ id: UUID) -> Bool { tasks[id] != nil }
    public func cancel(_ id: UUID) { tasks[id]?.cancel() }
    public func cancelAll() { tasks.values.forEach { $0.cancel() } }

    public func start(id: UUID, steps all: [ActionStep], stopOnError: Bool, focusApp: String?, context: ActionContext,
                      report: @escaping @MainActor (RunState) -> Void) {
        let steps = all.filter(\.enabled)
        guard !steps.isEmpty else { return report(.failed("Nút này chưa có action nào.")) }
        guard tasks.count < Self.maxConcurrent else { return report(.failed("Đang chạy quá nhiều chuỗi. Chờ chuỗi khác xong.")) }
        if !context.confirmed, steps.contains(where: { $0.action.isDestructive }) {
            return report(.failed("Action này cần xác nhận trên iPhone."))
        }
        let isQuick = steps.count == 1 && steps[0].delayMs == 0
        let previous = isQuick ? tail : nil
        let task = Task { @MainActor [self] in
            await previous?.value
            let result = await execute(steps, stopOnError: stopOnError, focusApp: focusApp, context: context, report: report)
            tasks[id] = nil
            report(result)
        }
        tasks[id] = task
        // Chỉ xếp hàng các nút phím/chữ; những việc chậm (HTTP, script) không được chặn nút khác.
        if isQuick, steps[0].action.usesInput { tail = task }
    }

    private func execute(_ steps: [ActionStep], stopOnError: Bool, focusApp: String?, context: ActionContext,
                         report: @MainActor (RunState) -> Void) async -> RunState {
        var errors: [String] = []
        var mayFocus = focusApp != nil
        for (i, step) in steps.enumerated() {
            if steps.count > 1 { report(.running(step: i + 1, of: steps.count)) }
            do {
                try Task.checkCancellation()
                if step.delayMs > 0 { try await Task.sleep(for: .milliseconds(step.delayMs)) }
                switch step.action {
                case .wait(let ms): try await Task.sleep(for: .milliseconds(ms))
                case .navigate(let n): context.navigate(n)
                case .app, .web:
                    mayFocus = false // chuỗi đã tự chuyển ứng dụng
                    try await performer.perform(step.action, context: context)
                default:
                    if step.action.usesInput {
                        let app = mayFocus ? focusApp : nil
                        mayFocus = false
                        try await input.run {
                            try Task.checkCancellation()
                            if let app { try await performer.focus(bundleID: app) }
                            try await performer.perform(step.action, context: context)
                        }
                    } else {
                        try await performer.perform(step.action, context: context)
                    }
                }
            } catch is CancellationError {
                return .cancelled
            } catch {
                if Task.isCancelled { return .cancelled }
                let text = steps.count > 1 ? "Bước \(i + 1): \(error.localizedDescription)" : error.localizedDescription
                if stopOnError { return .failed(text) }
                errors.append(text)
            }
        }
        return errors.isEmpty ? .done : .failed(errors.joined(separator: "\n"))
    }
}

extension DeckAction {
    /// Action gửi phím hoặc thao tác vào ứng dụng đang ở phía trước.
    var usesInput: Bool {
        switch self {
        case .hotkey, .text, .menu: return true
        case .clipboard(let c): return c.op != .set && c.op != .clear
        default: return false
        }
    }
}
