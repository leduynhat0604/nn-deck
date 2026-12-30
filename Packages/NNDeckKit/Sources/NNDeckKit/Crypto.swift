import CryptoKit
import Foundation

// Ghép đôi dùng CPace (draft-irtf-cfrg-cpace, CPACE-X25519-SHA512): mã PIN 6 số không bao giờ đi qua mạng
// và kẻ nghe lén không thể thử lần lượt mọi PIN ngoại tuyến. Mỗi lần kết nối chỉ thử được đúng một PIN.
// Các phiên sau đó dùng khoá 256 bit nhận được khi ghép đôi, cộng với khoá tạm thời để bảo mật chuyển tiếp.

public enum CryptoError: Error { case badPoint, badKey, authenticationFailed }

extension Data {
    public init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var d = Data(), i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            d.append(b); i = j
        }
        self = d
    }
    public var hex: String { map { String(format: "%02x", $0) }.joined() }
    public static func random(_ n: Int) -> Data { SymmetricKey(size: .init(bitCount: n * 8)).withUnsafeBytes { Data($0) } }
}

// MARK: - Trường GF(2^255 - 19), chỉ dùng để ánh xạ PIN lên đường cong

struct Fe: Equatable {
    var l: [UInt64] // 4 limb, little-endian, luôn < p

    static let p: [UInt64] = [0xffff_ffff_ffff_ffed, .max, .max, 0x7fff_ffff_ffff_ffff]
    static let zero = Fe(0), one = Fe(1)

    init(_ v: UInt64) { l = [v, 0, 0, 0] }
    private init(raw: [UInt64]) { l = raw; reduce() }

    init(littleEndian d: Data) {
        let b = [UInt8](d)
        var x = (0..<4).map { i in (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[i * 8 + $1]) << UInt64(8 * $1) } }
        x[3] &= 0x7fff_ffff_ffff_ffff
        self.init(raw: x)
    }

    var data: Data { Data(l.flatMap { limb in (0..<8).map { UInt8(truncatingIfNeeded: limb >> UInt64(8 * $0)) } }) }

    private static func geq(_ a: [UInt64], _ b: [UInt64]) -> Bool {
        for i in (0..<4).reversed() where a[i] != b[i] { return a[i] > b[i] }
        return true
    }
    private static func sub(_ a: [UInt64], _ b: [UInt64]) -> [UInt64] {
        var r = a, borrow: UInt64 = 0
        for i in 0..<4 {
            let (d1, o1) = a[i].subtractingReportingOverflow(b[i])
            let (d2, o2) = d1.subtractingReportingOverflow(borrow)
            r[i] = d2; borrow = (o1 || o2) ? 1 : 0
        }
        return r
    }
    private mutating func reduce() { while Self.geq(l, Self.p) { l = Self.sub(l, Self.p) } }

    static func + (a: Fe, b: Fe) -> Fe {
        var r = [UInt64](repeating: 0, count: 4), carry: UInt64 = 0
        for i in 0..<4 {
            let (s1, o1) = a.l[i].addingReportingOverflow(b.l[i])
            let (s2, o2) = s1.addingReportingOverflow(carry)
            r[i] = s2; carry = (o1 ? 1 : 0) + (o2 ? 1 : 0)
        }
        return Fe(raw: r) // tổng < 2^256 vì cả hai < 2^255
    }
    static prefix func - (a: Fe) -> Fe { a == zero ? a : Fe(raw: sub(p, a.l)) }

    static func * (a: Fe, b: Fe) -> Fe {
        var t = [UInt64](repeating: 0, count: 8)
        for i in 0..<4 {
            var carry: UInt64 = 0
            for j in 0..<4 {
                let (hi, lo) = a.l[i].multipliedFullWidth(by: b.l[j])
                let (s1, o1) = t[i + j].addingReportingOverflow(lo)
                let (s2, o2) = s1.addingReportingOverflow(carry)
                t[i + j] = s2
                carry = hi &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            t[i + 4] = carry
        }
        // 2^256 ≡ 38 (mod p)
        var r = Array(t[0..<4]), carry: UInt64 = 0
        for i in 0..<4 {
            let (hi, lo) = t[i + 4].multipliedFullWidth(by: 38)
            let (s1, o1) = r[i].addingReportingOverflow(lo)
            let (s2, o2) = s1.addingReportingOverflow(carry)
            r[i] = s2
            carry = hi &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
        }
        while carry != 0 {
            var add = carry &* 38
            carry = 0
            for i in 0..<4 {
                let (s, o) = r[i].addingReportingOverflow(add)
                r[i] = s; add = o ? 1 : 0
            }
            carry = add
        }
        return Fe(raw: r)
    }

    func pow(_ e: [UInt64]) -> Fe {
        var r = Fe.one
        for i in (0..<256).reversed() {
            r = r * r
            if (e[i / 64] >> UInt64(i % 64)) & 1 == 1 { r = r * self }
        }
        return r
    }
    var inverse: Fe { pow([0xffff_ffff_ffff_ffeb, .max, .max, 0x7fff_ffff_ffff_ffff]) }      // p - 2
    var isSquare: Bool {                                                                      // (p - 1) / 2
        let e = pow([0xffff_ffff_ffff_fff6, .max, .max, 0x3fff_ffff_ffff_ffff])
        return e == .one || e == .zero
    }

    /// Elligator 2 cho Curve25519 (RFC 9380 §6.7.1), chỉ trả về toạ độ u.
    static func elligator2(_ r: Fe) -> Fe {
        let a = Fe(486_662)
        let x1 = -(a * (Fe.one + Fe(2) * r * r).inverse)
        let gx1 = ((x1 + a) * x1 + Fe.one) * x1
        return gx1.isSquare ? x1 : -x1 + -a
    }
}

public struct CPace {
    static let dsi = Data("CPace255".utf8)

    static func prependLength(_ d: Data) -> Data {
        var n = d.count, out = Data()
        repeat {
            var b = UInt8(n & 0x7f); n >>= 7
            if n > 0 { b |= 0x80 }
            out.append(b)
        } while n > 0
        return out + d
    }
    static func lvCat(_ parts: Data...) -> Data { parts.reduce(Data()) { $0 + prependLength($1) } }

    static func generator(prs: Data, ci: Data, sid: Data) -> Data {
        let pad = max(0, 128 - 1 - prependLength(prs).count - prependLength(dsi).count)
        let s = lvCat(dsi, prs, Data(count: pad), ci, sid)
        return Fe.elligator2(Fe(littleEndian: Data(SHA512.hash(data: s)).prefix(32))).data
    }

    static func scalarMult(_ y: Data, _ point: Data) throws -> Data {
        guard point.count == 32 else { throw CryptoError.badPoint }
        let shared = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: y)
            .sharedSecretFromKeyAgreement(with: .init(rawRepresentation: point))
        let k = shared.withUnsafeBytes { Data($0) }
        guard k != Data(count: 32) else { throw CryptoError.badPoint }
        return k
    }

    let scalar: Data
    let sid: Data
    public let share: Data

    public init(pin: String, context: Data, sid: Data) throws {
        try self.init(prs: Data(pin.utf8), ci: context, sid: sid, scalar: .random(32))
    }

    init(prs: Data, ci: Data, sid: Data, scalar: Data) throws {
        self.scalar = scalar
        self.sid = sid
        share = try Self.scalarMult(scalar, Self.generator(prs: prs, ci: ci, sid: sid))
    }

    /// `initiator`/`responder` là (phần chia sẻ, dữ liệu gắn kèm) của iPhone và của Mac.
    public func sessionKey(peerShare: Data, initiator: (Data, Data), responder: (Data, Data)) throws -> Data {
        let k = try Self.scalarMult(scalar, peerShare)
        let transcript = Self.lvCat(initiator.0, initiator.1) + Self.lvCat(responder.0, responder.1)
        return Data(SHA512.hash(data: Self.lvCat(Self.dsi + Data("_ISK".utf8), sid, k) + transcript))
    }

    public static func confirmationTag(isk: Data, sid: Data, share: Data, ad: Data) -> Data {
        let key = SymmetricKey(data: SHA512.hash(data: Data("CPaceMac".utf8) + sid + isk))
        return Data(HMAC<SHA512>.authenticationCode(for: lvCat(share, ad), using: key))
    }
    public static func verify(tag: Data, isk: Data, sid: Data, share: Data, ad: Data) -> Bool {
        let key = SymmetricKey(data: SHA512.hash(data: Data("CPaceMac".utf8) + sid + isk))
        return HMAC<SHA512>.isValidAuthenticationCode(tag, authenticating: lvCat(share, ad), using: key)
    }
    public static func deviceKey(isk: Data, sid: Data) -> Data {
        HKDF<SHA512>.deriveKey(inputKeyMaterial: .init(data: isk), salt: sid,
                               info: Data("DeckLink device key v1".utf8), outputByteCount: 32)
            .withUnsafeBytes { Data($0) }
    }
}

// MARK: - Kênh mã hoá của phiên

/// Mã hoá hai chiều bằng ChaCha20-Poly1305 với bộ đếm tăng dần, nên gói bị phát lại hoặc đảo thứ tự đều bị từ chối.
public struct SecureChannel {
    private let sendKey: SymmetricKey, receiveKey: SymmetricKey
    private var sent: UInt64 = 0, received: UInt64 = 0

    public init(deviceKey: Data, ephemeral: Curve25519.KeyAgreement.PrivateKey, peer: Data, transcript: Data,
                isClient: Bool) throws {
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: peer))
        let ikm = SymmetricKey(data: shared.withUnsafeBytes { Data($0) } + deviceKey)
        let salt = Data(SHA256.hash(data: transcript))
        func key(_ label: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data(label.utf8), outputByteCount: 32)
        }
        let up = key("DeckLink v1 iphone->mac"), down = key("DeckLink v1 mac->iphone")
        sendKey = isClient ? up : down
        receiveKey = isClient ? down : up
    }

    private static func nonce(_ n: UInt64) throws -> ChaChaPoly.Nonce {
        try .init(data: Data(count: 4) + withUnsafeBytes(of: n.littleEndian) { Data($0) })
    }

    public mutating func seal(_ plain: Data) throws -> Data {
        let box = try ChaChaPoly.seal(plain, using: sendKey, nonce: Self.nonce(sent))
        sent += 1
        return Data() + box.ciphertext + box.tag
    }

    public mutating func open(_ data: Data) throws -> Data {
        guard data.count >= 16 else { throw CryptoError.authenticationFailed }
        let box = try ChaChaPoly.SealedBox(nonce: Self.nonce(received), ciphertext: data.dropLast(16), tag: data.suffix(16))
        guard let plain = try? ChaChaPoly.open(box, using: receiveKey) else { throw CryptoError.authenticationFailed }
        received += 1
        return plain
    }
}
