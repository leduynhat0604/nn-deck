import Foundation

public struct UsageLimit: Codable, Equatable, Identifiable, Sendable {
    public var service: String
    /// Độ dài chu kỳ tính theo phút, ví dụ 300 là 5 giờ.
    public var windowMinutes: Int
    public var usedPercent: Double
    public var resetsAt: Double?
    /// Lúc ứng dụng gốc ghi số này.
    public var measuredAt: Double
    public var id: String { "\(service)-\(windowMinutes)" }
    public init(service: String, windowMinutes: Int, usedPercent: Double, resetsAt: Double?, measuredAt: Double) {
        self.service = service; self.windowMinutes = windowMinutes; self.usedPercent = usedPercent
        self.resetsAt = resetsAt; self.measuredAt = measuredAt
    }
    /// Chu kỳ đã bắt đầu lại sau lần ghi cuối, nên con số không còn đúng.
    public func isExpired(now: Double) -> Bool { now >= (resetsAt ?? measuredAt + Double(windowMinutes) * 60) }
}

public struct MacInfo: Codable, Equatable, Sendable {
    public var chipTemperature: Double?
    public var cpuPercent: Double?
    public var memoryPercent: Double?
    public var usage: [UsageLimit]
    public init(chipTemperature: Double? = nil, cpuPercent: Double? = nil, memoryPercent: Double? = nil, usage: [UsageLimit] = []) {
        self.chipTemperature = chipTemperature; self.cpuPercent = cpuPercent; self.memoryPercent = memoryPercent; self.usage = usage
    }
}

public enum ScreenCommand: Codable, Equatable, Sendable {
    /// `fit`: thu cửa sổ Claude về khổ dọc cho dễ đọc trên iPhone; trả lại khổ cũ khi dừng.
    case start(fit: Bool)
    case stop
    case received
    /// Toạ độ từ 0 đến 1 trong cửa sổ.
    case tap(x: Double, y: Double)
    case scroll(x: Double, y: Double, dy: Double)
    case escape
}

public enum ScreenUpdate: Codable, Equatable, Sendable {
    case frame(Data)
    case unavailable(String)
}
