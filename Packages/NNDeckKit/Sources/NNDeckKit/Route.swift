import Foundation
import Network

/// Một cách để tới Mac.
public enum RouteKind: String, CaseIterable, Sendable {
    case wifi, address, direct, cable

    public var title: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .address: return "Địa chỉ đã nhớ"
        case .direct: return "Trực tiếp hai máy"
        case .cable: return "Cáp USB"
        }
    }
    public var detail: String {
        switch self {
        case .wifi: return "Tự tìm Mac trong cùng mạng"
        case .address: return "Gọi thẳng địa chỉ IP của Mac"
        case .direct: return "Không cần router, hai máy để gần nhau và bật Wi-Fi"
        case .cable: return "Cắm iPhone vào Mac"
        }
    }
}

struct Route {
    let kind: RouteKind
    let endpoint: NWEndpoint
    /// Chờ bao lâu mới thử, để đường tốt hơn có cơ hội nối trước.
    let delay: Double
    var key: String { "\(kind.rawValue) \(endpoint)" }

    @MainActor func parameters() -> NWParameters {
        let p = WebSocketPeer.parameters()
        #if os(iOS) && !targetEnvironment(simulator)
        switch kind {
        case .wifi: p.requiredInterfaceType = .wifi
        case .address: break
        case .direct: p.includePeerToPeer = true
        case .cable: p.prohibitedInterfaceTypes = [.wifi, .cellular]
        }
        #endif
        return p
    }
}

extension WebSocketPeer {
    /// Đường mạng mà kết nối này thật sự đang dùng, có thể khác với cách tìm ra Mac.
    func actualKind(_ planned: RouteKind) -> RouteKind {
        guard let path = connection.currentPath else { return planned }
        if let n = path.availableInterfaces.first?.name, n.hasPrefix("awdl") || n.hasPrefix("llw") { return .direct }
        #if os(iOS) && !targetEnvironment(simulator)
        if !path.usesInterfaceType(.wifi), !path.usesInterfaceType(.cellular) { return .cable }
        if planned != .address { return .wifi }
        #endif
        return planned
    }
}
