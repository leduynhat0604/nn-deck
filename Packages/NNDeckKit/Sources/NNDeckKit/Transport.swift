import Foundation
import Network

/// Một kết nối WebSocket (nhị phân) trên Network.framework, dùng cho cả hai phía. Mọi callback chạy trên main queue.
@MainActor
public final class WebSocketPeer {
    public enum Event { case ready, message(Data), closed(String) }

    public let connection: NWConnection
    public var onEvent: ((Event) -> Void)?
    private var finished = false

    nonisolated public static func parameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 4
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let p = NWParameters(tls: nil, tcp: tcp)
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 8 << 20
        p.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        p.serviceClass = .responsiveData
        return p
    }

    public init(_ connection: NWConnection) { self.connection = connection }

    public convenience init(to endpoint: NWEndpoint, using p: NWParameters = WebSocketPeer.parameters()) {
        self.init(NWConnection(to: Self.webSocketEndpoint(endpoint), using: p))
    }

    /// Địa chỉ link-local gắn với một giao diện mạng của máy này nên không lưu lại để dùng lần sau.
    static func isReusable(_ host: String) -> Bool { !host.lowercased().hasPrefix("fe80") }

    /// Bắt tay WebSocket cần một URL; đưa thẳng host:port thì Network.framework huỷ kết nối (ECONNABORTED).
    static func webSocketEndpoint(_ e: NWEndpoint) -> NWEndpoint {
        guard case .hostPort(let host, let port) = e else { return e }
        var h: String
        switch host {
        case .ipv4(let a): h = "\(a)"
        case .ipv6(let a): h = "[" + "\(a)".replacingOccurrences(of: "%", with: "%25") + "]"
        case .name(let n, _): h = n.contains(":") ? "[" + n.replacingOccurrences(of: "%", with: "%25") + "]" : n
        @unknown default: return e
        }
        return URL(string: "ws://\(h):\(port.rawValue)/").map { .url($0) } ?? e
    }

    public func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .ready: self.onEvent?(.ready); self.receive()
                case .failed(let e): self.finish(Self.describe(e))
                case .waiting(let e): self.finish(Self.describe(e)) // tự quản lý việc thử lại
                case .cancelled: self.finish("Đã đóng kết nối")
                default: break
                }
            }
        }
        // Rút cáp hoặc mất Wi-Fi: báo đứt ngay để nối lại bằng đường khác, không đợi hết giờ.
        connection.viabilityUpdateHandler = { [weak self] viable in
            MainActor.assumeIsolated { if !viable { self?.finish("Mất đường mạng") } }
        }
        connection.start(queue: .main)
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, context, _, error in
            MainActor.assumeIsolated {
                guard let self, !self.finished else { return }
                if let error { return self.finish(Self.describe(error)) }
                let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                switch meta?.opcode {
                case .binary: if let data { self.onEvent?(.message(data)) }
                case .close, nil: return self.finish("Phía bên kia đã đóng kết nối")
                default: break
                }
                self.receive()
            }
        }
    }

    public func send(_ data: Data, then: (() -> Void)? = nil) {
        guard !finished else { return }
        let ctx = NWConnection.ContentContext(identifier: "m", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
        connection.send(content: data, contentContext: ctx, isComplete: true, completion: .contentProcessed { [weak self] e in
            MainActor.assumeIsolated {
                if let e { self?.finish(Self.describe(e)) }
                then?()
            }
        })
    }

    public func close(_ reason: String = "Đã đóng kết nối") { finish(reason) }

    private func finish(_ reason: String) {
        guard !finished else { return }
        finished = true
        connection.cancel()
        onEvent?(.closed(reason))
        onEvent = nil
    }

    /// Địa chỉ IP thật của phía bên kia, để lần sau kết nối thẳng khi Bonjour bị chặn.
    public var remoteAddress: (host: String, port: UInt16)? {
        guard case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint else { return nil }
        var s: String
        switch host {
        case .ipv4(let a): s = "\(a)"
        case .ipv6(let a): s = "\(a)"
        case .name(let n, _): s = n
        @unknown default: return nil
        }
        // IPv4 được bọc trong IPv6 và hậu tố giao diện mạng không dùng lại được.
        if s.hasPrefix("::ffff:") { s = String(s.dropFirst(7)) }
        if !s.lowercased().hasPrefix("fe80"), let i = s.firstIndex(of: "%") { s = String(s[..<i]) }
        return (s, port.rawValue)
    }

    /// Mac trả lời nhưng không có gì lắng nghe ở cổng đó.
    static let refused = "NN Deck trên Mac chưa mở"

    static func describe(_ e: NWError) -> String {
        switch e {
        case .posix(let c):
            switch c {
            case .ECONNREFUSED: return refused
            case .ETIMEDOUT: return "Hết thời gian chờ"
            case .EHOSTUNREACH, .ENETUNREACH, .EHOSTDOWN: return "Không tới được Mac (khác mạng Wi-Fi?)"
            case .ENETDOWN: return "Mạng đang tắt"
            case .EPERM, .EACCES: return "Hệ điều hành chặn truy cập mạng cục bộ (\(c.rawValue))"
            case .EADDRINUSE: return "Cổng đang được ứng dụng khác dùng"
            default: return "Lỗi mạng \(c.rawValue)"
            }
        case .dns(let code) where code == -65570: return "Chưa cho phép truy cập Mạng cục bộ"
        default: return e.localizedDescription
        }
    }
}
