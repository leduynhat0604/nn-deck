import XCTest
@testable import NNDeckKit

final class RGBTests: XCTestCase {
    func testRingIsSeamless() {
        for p in [RGBGradientEngine.spectrum, [.init(hex: "#00E5FF"), .init(hex: "#FF2D95")]] {
            let r = RGBGradientEngine.ring(p)
            for i in r.indices {
                let a = r[i], b = r[(i + 1) % r.count]
                // Kể cả mối nối cuối-đầu: không có bước nhảy màu lớn.
                XCTAssertLessThan(max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)), 0.45)
            }
            XCTAssertEqual(r[0], p[0])
        }
    }
    func testAnglesFollowPerimeterEvenly() {
        for (w, h) in [(380.0, 834.0), (834.0, 380.0)] {
            let a = RGBGradientEngine.angles(width: w, height: h, radius: 42)
            XCTAssertEqual(a.first, 0); XCTAssertEqual(a.last, 1)
            for i in 1..<a.count { XCTAssertGreaterThan(a[i], a[i - 1]) }
            XCTAssertEqual(a[36], 0.5, accuracy: 1e-9)   // nửa vòng là đúng giữa cạnh đáy
            XCTAssertEqual(a[18], 0.25, accuracy: 1e-9)  // một phần tư vòng là giữa cạnh phải
            for i in 0...72 { XCTAssertEqual(a[i] + a[72 - i], 1, accuracy: 1e-9) }
        }
    }
    func testSettingsSurviveBadAndMissingFields() throws {
        let s = try JSONDecoder().decode(RGBSettings.self, from: Data(#"{"mode":"audio","speed":99,"glow":-1}"#.utf8))
        XCTAssertEqual(s.mode, .rainbow); XCTAssertEqual(s.speed, 3); XCTAssertEqual(s.glow, 0)
        var t = RGBSettings(); t.mode = .dual; t.enabled = false
        XCTAssertEqual(t.mode, .off)
        t = try JSONDecoder().decode(RGBSettings.self, from: JSONEncoder().encode(t)); t.enabled = true
        XCTAssertEqual(t.mode, .dual)
    }
}
