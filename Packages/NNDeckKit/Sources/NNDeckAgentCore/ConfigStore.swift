import NNDeckKit
import Foundation
import Observation

/// Nơi lưu cấu hình gốc trên Mac: ghi nguyên tử, tự sao lưu, tự khôi phục khi tệp hỏng.
@MainActor
@Observable
public final class ConfigStore {
    public private(set) var config: DeckConfig
    @ObservationIgnored public var onChange: ((_ exceptSession: UUID?) -> Void)?
    @ObservationIgnored public private(set) var startupNotice: String?

    public let directory: URL
    private var file: URL { directory.appendingPathComponent("config.json") }
    private var assetsDir: URL { directory.appendingPathComponent("assets") }
    private var backupsDir: URL { directory.appendingPathComponent("backups") }
    private static let keepBackups = 30

    public init(directory: URL, defaults: () -> [Profile]) throws {
        self.directory = directory
        config = DeckConfig()
        let fm = FileManager.default
        for d in [directory, directory.appendingPathComponent("assets"), directory.appendingPathComponent("backups")] {
            try fm.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        if fm.fileExists(atPath: file.path) {
            if let c = Self.load(file) {
                config = c
            } else {
                // Không bao giờ ghi đè tệp hỏng: giữ lại rồi lấy bản sao lưu mới nhất còn đọc được.
                let kept = "config-hong-\(Self.stamp(Date())).json"
                try fm.moveItem(at: file, to: directory.appendingPathComponent(kept))
                if let good = backups().lazy.compactMap({ Self.load(self.backupsDir.appendingPathComponent($0.id)) }).first {
                    config = good
                    startupNotice = "Tệp cấu hình bị hỏng, đã khôi phục từ bản sao lưu gần nhất. Tệp cũ được giữ là \(kept)."
                } else {
                    config = DeckConfig(revision: 1, profiles: Self.stamped(defaults()))
                    startupNotice = "Tệp cấu hình bị hỏng và chưa có bản sao lưu, đã tạo lại cấu hình mẫu. Tệp cũ được giữ là \(kept)."
                }
                try write()
            }
        } else {
            config = DeckConfig(revision: 1, profiles: Self.stamped(defaults()))
            try write()
        }
        if backups().first.map({ Date().timeIntervalSince($0.date) > 86_400 }) ?? true { try? makeBackup() }
    }

    private static func stamped(_ p: [Profile]) -> [Profile] { p.map { var q = $0; q.version = 1; return q } }
    private static func load(_ url: URL) -> DeckConfig? {
        guard let d = try? Data(contentsOf: url), let c = try? Wire.decode(DeckConfig.self, d) else { return nil }
        return c
    }
    private static func stamp(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f.string(from: d)
    }

    private func write() throws {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(config).write(to: file, options: .atomic)
    }

    private func commit(except session: UUID? = nil, _ body: (inout DeckConfig) -> Void) throws {
        let old = config
        var c = config
        body(&c)
        c.revision += 1
        config = c
        do { try write() } catch { config = old; throw error }
        onChange?(session)
    }

    // MARK: Profile

    /// Lưu với kiểm tra xung đột: `profile.version` phải khớp phiên bản đang có trên Mac.
    public func save(_ profile: Profile, session: UUID? = nil) throws -> SaveResult {
        let current = config.profile(profile.id)
        guard (current?.version ?? 0) == profile.version else {
            return SaveResult(profileID: profile.id, accepted: false, current: current, missingAssets: [])
        }
        var p = profile
        p.version += 1
        try commit(except: session) { c in
            if let i = c.profiles.firstIndex(where: { $0.id == p.id }) { c.profiles[i] = p } else { c.profiles.append(p) }
        }
        return SaveResult(profileID: p.id, accepted: true, current: p, missingAssets: p.assetIDs.filter { asset($0) == nil })
    }

    public func delete(_ id: UUID) throws {
        guard config.profile(id) != nil else { onChange?(nil); return }
        try makeBackup()
        try commit { $0.profiles.removeAll { $0.id == id } }
    }

    public func reorder(_ ids: [UUID], session: UUID? = nil) throws {
        try commit(except: session) { $0.profiles = ConfigReplica.ordered($0.profiles, by: ids) }
    }

    public func duplicate(_ id: UUID) throws {
        guard let i = config.profiles.firstIndex(where: { $0.id == id }) else { return }
        var copy = config.profiles[i].duplicated(name: config.profiles[i].name + " (bản sao)")
        copy.version = 1
        try commit { $0.profiles.insert(copy, at: i + 1) }
    }

    public func addSamples(_ samples: [Profile]) throws {
        try commit { $0.profiles += Self.stamped(samples.map { $0.duplicated() }) }
    }

    // MARK: Hình ảnh

    public func asset(_ id: String) -> Data? {
        AssetID.isValid(id) ? try? Data(contentsOf: assetsDir.appendingPathComponent(id)) : nil
    }
    @discardableResult
    public func putAsset(_ d: Data) throws -> String {
        guard d.count <= NNDeckInfo.maxAssetBytes else { throw AgentError("Hình ảnh quá lớn.") }
        let id = AssetID.make(d), url = assetsDir.appendingPathComponent(id)
        if !FileManager.default.fileExists(atPath: url.path) { try d.write(to: url, options: .atomic) }
        return id
    }

    // MARK: Xuất, nhập, sao lưu

    public func export(_ ids: [UUID]?) -> DeckArchive {
        let list = ids.map { ids in config.profiles.filter { ids.contains($0.id) } } ?? config.profiles
        return DeckArchive.make(list, kind: ids == nil ? .backup : .profile, asset: asset)
    }

    /// Nhập tệp: luôn thêm profile mới, không ghi đè.
    @discardableResult
    public func importArchive(_ data: Data) throws -> [Profile] {
        let a = try DeckArchive.decode(data)
        for d in a.assets.values { try putAsset(d) }
        let new = Self.stamped(a.profiles.map { p in
            p.duplicated(name: config.profiles.contains { $0.name == p.name } ? p.name + " (nhập)" : p.name)
        })
        try commit { $0.profiles += new }
        return new
    }

    /// Thay toàn bộ cấu hình bằng nội dung tệp sao lưu (có sao lưu trạng thái hiện tại trước).
    public func restore(archive data: Data) throws {
        let a = try DeckArchive.decode(data)
        for d in a.assets.values { try putAsset(d) }
        try replaceAll(a.profiles)
    }

    private func replaceAll(_ profiles: [Profile]) throws {
        try makeBackup()
        let old = config
        try commit { c in
            // Tăng phiên bản để iPhone nhận ra đây là nội dung mới.
            c.profiles = profiles.map { p in
                var q = p
                q.version = max(p.version, old.profile(p.id)?.version ?? 0) + 1
                return q
            }
        }
    }

    public func backups() -> [BackupInfo] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return urls.filter { $0.pathExtension == "json" }.compactMap { u in
            guard let date = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  let c = Self.load(u) else { return nil }
            return BackupInfo(id: u.lastPathComponent, date: date, profiles: c.profiles.count)
        }.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    public func makeBackup() throws {
        let url = backupsDir.appendingPathComponent("config-\(Self.stamp(Date())).json")
        try JSONEncoder().encode(config).write(to: url, options: .atomic)
        for old in backups().dropFirst(Self.keepBackups) {
            try? FileManager.default.removeItem(at: backupsDir.appendingPathComponent(old.id))
        }
    }

    public func restoreBackup(_ id: String) throws {
        guard backups().contains(where: { $0.id == id }), let c = Self.load(backupsDir.appendingPathComponent(id)) else {
            throw AgentError("Không đọc được bản sao lưu.")
        }
        try replaceAll(c.profiles)
    }
}

public struct AgentError: LocalizedError, Equatable {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}
