import Foundation

/// Bản cấu hình trên iPhone cùng những thay đổi chưa được Mac xác nhận.
/// Sửa ngoại tuyến vẫn được giữ; nếu Mac cũng đã đổi cùng profile thì bản của iPhone trở thành bản sao riêng.
public struct ConfigReplica: Codable, Equatable, Sendable {
    public private(set) var config: DeckConfig
    public private(set) var dirty: Set<UUID> = []
    public private(set) var deleted: [UUID: Int] = [:]
    public private(set) var orderDirty = false

    public init(config: DeckConfig = .init()) { self.config = config }

    public var hasPendingChanges: Bool { !dirty.isEmpty || !deleted.isEmpty || orderDirty }

    public mutating func upsert(_ profile: Profile) {
        if let i = config.profiles.firstIndex(where: { $0.id == profile.id }) {
            guard config.profiles[i] != profile else { return }
            var p = profile
            p.version = config.profiles[i].version // phiên bản chỉ do Mac cấp
            config.profiles[i] = p
        } else {
            config.profiles.append(profile)
        }
        dirty.insert(profile.id)
    }

    public mutating func delete(_ id: UUID) {
        guard let p = config.profile(id) else { return }
        config.profiles.removeAll { $0.id == id }
        dirty.remove(id)
        if p.version > 0 { deleted[id] = p.version }
    }

    public mutating func reorder(_ ids: [UUID]) {
        config.profiles = Self.ordered(config.profiles, by: ids)
        orderDirty = true
    }

    public static func ordered(_ profiles: [Profile], by ids: [UUID]) -> [Profile] {
        let rank = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return profiles.enumerated().sorted {
            (rank[$0.element.id] ?? Int.max, $0.offset) < (rank[$1.element.id] ?? Int.max, $1.offset)
        }.map(\.element)
    }

    /// Hợp nhất cấu hình mới từ Mac, giữ lại các thay đổi chưa gửi.
    public mutating func merge(_ server: DeckConfig) {
        let local = config
        var merged = server
        merged.profiles = server.profiles.compactMap { p in
            if deleted[p.id] != nil { return nil }
            return dirty.contains(p.id) ? local.profile(p.id) ?? p : p
        }
        for p in local.profiles where dirty.contains(p.id) && server.profile(p.id) == nil { merged.profiles.append(p) }
        deleted = deleted.filter { server.profile($0.key) != nil }
        if orderDirty { merged.profiles = Self.ordered(merged.profiles, by: local.profiles.map(\.id)) }
        config = merged
    }

    /// Xử lý phản hồi lưu. Trả về tên bản sao nếu có xung đột.
    @discardableResult
    public mutating func acknowledge(_ r: SaveResult, sent: Profile) -> String? {
        guard let i = config.profiles.firstIndex(where: { $0.id == r.profileID }) else { return nil }
        if r.accepted {
            var expected = sent
            expected.version = config.profiles[i].version
            if config.profiles[i] == expected { dirty.remove(r.profileID) }
            config.profiles[i].version = r.current?.version ?? sent.version
            return nil
        }
        guard let current = r.current else { // đã bị xoá trên Mac: tạo lại để không mất công chỉnh sửa
            config.profiles[i].version = 0
            return nil
        }
        let mine = config.profiles[i].duplicated(name: config.profiles[i].name + " (bản iPhone)")
        config.profiles[i] = current
        config.profiles.insert(mine, at: i + 1)
        dirty.remove(r.profileID)
        dirty.insert(mine.id)
        return mine.name
    }

    public mutating func orderSent() { orderDirty = false }
}
