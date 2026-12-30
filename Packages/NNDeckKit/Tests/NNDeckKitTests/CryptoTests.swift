import CryptoKit
import XCTest
@testable import NNDeckKit

final class CryptoTests: XCTestCase {
    /// Vector chính thức trong draft-irtf-cfrg-cpace-13, phụ lục B.1.
    func testCPaceOfficialVectors() throws {
        let prs = Data("Password".utf8)
        let ci = Data(hex: "6f630b425f726573706f6e6465720b415f696e69746961746f72")!
        let sid = Data(hex: "7e4b4791d6a8ef019b936c79fb7f2c57")!
        XCTAssertEqual(CPace.generator(prs: prs, ci: ci, sid: sid).hex,
                       "64e8099e3ea682cfdc5cb665c057ebb514d06bf23ebc9f743b51b82242327074")
        let a = try CPace(prs: prs, ci: ci, sid: sid,
                          scalar: Data(hex: "21b4f4bd9e64ed355c3eb676a28ebedaf6d8f17bdc365995b319097153044080")!)
        let b = try CPace(prs: prs, ci: ci, sid: sid,
                          scalar: Data(hex: "848b0779ff415f0af4ea14df9dd1d3c29ac41d836c7808896c4eba19c51ac40a")!)
        XCTAssertEqual(a.share.hex, "1b02dad6dbd29a07b6d28c9e04cb2f184f0734350e32bb7e62ff9dbcfdb63d15")
        XCTAssertEqual(b.share.hex, "20cda5955f82c4931545bcbf40758ce1010d7db4db2a907013d79c7a8fcf957f")
        let i = (a.share, Data("ADa".utf8)), r = (b.share, Data("ADb".utf8))
        let isk = "a051ee5ee2499d16da3f69f430218b8ea94a18a45b67f9e86495b382c33d14a5c38cecc0cc834f960e39e0d1bf7d76b9ef5d54eecc5e0f386c97ad12da8c3d5f"
        XCTAssertEqual(try a.sessionKey(peerShare: b.share, initiator: i, responder: r).hex, isk)
        XCTAssertEqual(try b.sessionKey(peerShare: a.share, initiator: i, responder: r).hex, isk)
    }

    func testLowOrderPointsRejected() {
        let s = Data(hex: "af46e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449aff")!
        for u in ["0000000000000000000000000000000000000000000000000000000000000000",
                  "0100000000000000000000000000000000000000000000000000000000000000",
                  "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
                  "e0eb7a7c3b41b8ae1656e3faf19fc46ada098deb9c32b1fd866205165f49b800",
                  "5f9c95bca3508c24b1d0b1559c83ef5b04445cc4581c8e86d8224eddd09f1157"] {
            XCTAssertThrowsError(try CPace.scalarMult(s, Data(hex: u)!))
        }
    }

    func testWrongPINGivesDifferentKey() throws {
        let sid = Data.random(16)
        let a = try CPace(pin: "123456", context: Data(), sid: sid), b = try CPace(pin: "123457", context: Data(), sid: sid)
        let i = (a.share, Data()), r = (b.share, Data())
        XCTAssertNotEqual(try a.sessionKey(peerShare: b.share, initiator: i, responder: r),
                          try b.sessionKey(peerShare: a.share, initiator: i, responder: r))
    }

    func testChannelRejectsReplayTamperAndWrongKey() throws {
        let key = Data.random(32), c = Curve25519.KeyAgreement.PrivateKey(), s = Curve25519.KeyAgreement.PrivateKey()
        func channel(_ k: Data, client: Bool) throws -> SecureChannel {
            try SecureChannel(deviceKey: k, ephemeral: client ? c : s,
                              peer: (client ? s : c).publicKey.rawRepresentation, transcript: Data("t".utf8), isClient: client)
        }
        var client = try channel(key, client: true), server = try channel(key, client: false)
        let m1 = try client.seal(Data("một".utf8)), m2 = try client.seal(Data("hai".utf8))
        XCTAssertEqual(try server.open(m1), Data("một".utf8))
        XCTAssertThrowsError(try server.open(m1), "phát lại phải bị từ chối")
        var bad = m2; bad[0] ^= 1
        XCTAssertThrowsError(try server.open(bad))
        XCTAssertEqual(try server.open(m2), Data("hai".utf8))
        var stranger = try channel(.random(32), client: false)
        XCTAssertThrowsError(try stranger.open(m1))
    }
}
