import NNDeckKit
import Foundation
import Observation

public struct PairedDevice: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var model: String
    public var pairedAt: Date
    public var lastSeen: Date?
    public var view: ViewState?
}

/// Danh sách iPhone đã ghép đôi. Khoá nằm trong Keychain, tệp JSON chỉ chứa tên và ngày.
@MainActor
@Observable
public final class DeviceStore {
    public private(set) var devices: [PairedDevice] = []
    private let file: URL
    @ObservationIgnored private let secrets: SecretStore
    public let serverID: String

    public init(directory: URL, secrets: SecretStore) throws {
        file = directory.appendingPathComponent("devices.json")
        self.secrets = secrets
        let idFile = directory.appendingPathComponent("server-id")
        if let s = try? String(contentsOf: idFile, encoding: .utf8), !s.isEmpty {
            serverID = s
        } else {
            serverID = UUID().uuidString
            try Data(serverID.utf8).write(to: idFile, options: .atomic)
        }
        if let d = try? Data(contentsOf: file) { devices = (try? Wire.decode([PairedDevice].self, d)) ?? [] }
    }

    public func key(_ id: String) -> Data? {
        devices.contains { $0.id == id } ? secrets.read("device-" + id) : nil
    }

    func add(id: String, name: String, key: Data) throws {
        try secrets.write(key, "device-" + id)
        let view = devices.first { $0.id == id }?.view
        devices.removeAll { $0.id == id }
        devices.append(PairedDevice(id: id, name: name, model: "", pairedAt: Date(), view: view))
        save()
    }

    func seen(_ id: String, model: String) { modify(id) { $0.lastSeen = Date(); $0.model = model } }
    func setView(_ id: String, _ v: ViewState) { modify(id) { $0.view = v } }

    func remove(_ id: String) {
        secrets.delete("device-" + id)
        devices.removeAll { $0.id == id }
        save()
    }

    private func modify(_ id: String, _ body: (inout PairedDevice) -> Void) {
        guard let i = devices.firstIndex(where: { $0.id == id }) else { return }
        body(&devices[i])
        save()
    }
    private func save() { try? Wire.encode(devices).write(to: file, options: .atomic) }
}
