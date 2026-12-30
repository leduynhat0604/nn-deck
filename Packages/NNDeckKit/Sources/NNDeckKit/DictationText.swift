import Foundation

/// Ghép chữ từ bộ nhận dạng giọng nói. Trên iOS 18, sau một quãng ngừng bộ nhận dạng bắt đầu lại từ đầu và bỏ phần đã nói,
/// nên phần đó phải được giữ lại ở đây.
public struct DictationText: Equatable, Sendable {
    public private(set) var committed = ""
    public private(set) var current = ""
    private var ended = false

    public init(_ text: String = "") { committed = text }

    public var full: String { Self.join(committed, current) }

    /// `utteranceEnded`: bộ nhận dạng báo vừa hết một câu nói.
    public mutating func update(_ new: String, utteranceEnded: Bool = false) {
        if new.isEmpty { ended = ended || utteranceEnded; return }
        let shared = new.lowercased().commonPrefix(with: current.lowercased()).count
        let unrelated = shared * 2 < min(new.count, current.count)
        if !current.isEmpty, unrelated, ended || new.count * 10 < current.count * 6 { commit() }
        current = new
        ended = utteranceEnded
    }

    /// Chốt phần đang nghe, trước khi bắt đầu một lượt nhận dạng mới.
    public mutating func commit() { committed = full; current = ""; ended = false }

    private static func join(_ a: String, _ b: String) -> String {
        if a.isEmpty || b.isEmpty { return a + b }
        return a.last!.isWhitespace ? a + b : a + " " + b
    }
}
