import Foundation

/// Nhận ra bàn tay đưa lại gần từ những khung hình rất nhỏ của camera trước.
/// Tay ở gần che phần lớn khung hình cùng lúc; người đi ngang phía xa chỉ đổi một phần nhỏ.
public struct HandApproach: Sendable {
    public var threshold: Float = 0.11     // độ sáng một ô phải lệch chừng này so với nền
    public var coverage: Float = 0.42      // phần khung hình phải đổi
    private var base: [Float] = [], seen = 0, hits = 0
    private static let warmup = 15

    public init() {}

    /// Học lại nền, dùng khi ảnh trên màn hình đổi và hắt ánh sáng khác ra phòng.
    public mutating func settle() { seen = 0; hits = 0 }

    /// `cells`: độ sáng trung bình 0...1 của từng ô. Trả về true khi có tay lại gần.
    public mutating func feed(_ cells: [Float]) -> Bool {
        guard !cells.isEmpty else { return false }
        if base.count != cells.count { base = cells; seen = 0; hits = 0 }
        let learning = seen < Self.warmup
        var changed = 0
        for i in cells.indices {
            let d = cells[i] - base[i]
            if abs(d) > threshold { changed += 1 }
            base[i] += d * (learning ? 0.4 : 0.03)
        }
        if learning { seen += 1; return false }
        hits = Float(changed) >= coverage * Float(cells.count) ? hits + 1 : 0
        return hits >= 2 // một khung nhiễu không đủ
    }
}
