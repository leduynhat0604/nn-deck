import CryptoKit
import Foundation

public enum AssetID {
    public static func make(_ data: Data) -> String { Data(SHA256.hash(data: data)).hex }
    /// Chỉ chấp nhận chuỗi SHA-256 dạng hex, nên không thể dùng để thoát khỏi thư mục lưu ảnh.
    public static func isValid(_ id: String) -> Bool {
        id.count == 64 && id.allSatisfy { "0123456789abcdef".contains($0) }
    }
}

/// Tệp JSON để xuất/nhập một profile hoặc sao lưu toàn bộ, đã kèm hình ảnh.
public struct DeckArchive: Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case profile, backup }
    public var format: String
    public var kind: Kind
    public var version: Int
    public var created: Date
    public var profiles: [Profile]
    public var assets: [String: Data]

    public static let format = "decklink"

    public init(kind: Kind, profiles: [Profile], assets: [String: Data]) {
        format = Self.format; self.kind = kind; version = 1; created = Date()
        self.profiles = profiles; self.assets = assets
    }

    public static func make(_ profiles: [Profile], kind: Kind, asset: (String) -> Data?) -> DeckArchive {
        let ids = profiles.reduce(into: Set<String>()) { $0.formUnion($1.assetIDs) }
        var assets: [String: Data] = [:]
        for id in ids { assets[id] = asset(id) }
        return DeckArchive(kind: kind, profiles: profiles, assets: assets)
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(self)
    }

    public static func decode(_ data: Data) throws -> DeckArchive {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let a = try? d.decode(DeckArchive.self, from: data), a.format == format, !a.profiles.isEmpty else {
            throw ArchiveError.notNNDeck
        }
        guard a.version <= 1 else { throw ArchiveError.tooNew }
        // Ảnh phải đúng với mã băm của nó.
        guard a.assets.allSatisfy({ AssetID.make($0.value) == $0.key && $0.value.count <= NNDeckInfo.maxAssetBytes }) else {
            throw ArchiveError.corrupt
        }
        return a
    }

    public var suggestedFilename: String {
        let base = kind == .backup ? "NN-Deck-Backup" : (profiles.first?.name ?? "Profile")
        let clean = base.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return kind == .backup ? "\(clean)-\(f.string(from: created)).json" : "\(clean).nndeck.json"
    }
}

public enum ArchiveError: LocalizedError {
    case notNNDeck, tooNew, corrupt
    public var errorDescription: String? {
        switch self {
        case .notNNDeck: return "Tệp này không phải profile hoặc bản sao lưu của NN Deck."
        case .tooNew: return "Tệp được tạo bởi phiên bản NN Deck mới hơn. Hãy cập nhật ứng dụng."
        case .corrupt: return "Tệp bị hỏng: hình ảnh không khớp mã kiểm tra."
        }
    }
}
