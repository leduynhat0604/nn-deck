import XCTest
@testable import NNDeckKit

final class HandApproachTests: XCTestCase {
    private func room(_ noise: Float = 0.02) -> [Float] { (0..<192).map { 0.3 + Float($0 % 7) * 0.05 + .random(in: -noise...noise) } }
    private func covered(_ part: Double, by v: Float = 0.75) -> [Float] { var r = room(); for i in 0..<Int(192 * part) { r[i] = v }; return r }
    private func ready() -> HandApproach { var h = HandApproach(); for _ in 0..<40 { XCTAssertFalse(h.feed(room())) }; return h }

    func testHandNearWakes() { var h = ready(); XCTAssertFalse(h.feed(covered(0.7))); XCTAssertTrue(h.feed(covered(0.7))) }
    func testDarkHandWakes() { var h = ready(); _ = h.feed(covered(0.8, by: 0.05)); XCTAssertTrue(h.feed(covered(0.8, by: 0.05))) }
    func testPersonFarAwayDoesNot() { var h = ready(); for _ in 0..<60 { XCTAssertFalse(h.feed(covered(0.25))) } }
    func testSingleGlitchDoesNot() { var h = ready(); XCTAssertFalse(h.feed(covered(1))); XCTAssertFalse(h.feed(room())); XCTAssertFalse(h.feed(room())) }
    func testSlowDaylightDoesNot() { var h = ready(); for i in 0..<600 { XCTAssertFalse(h.feed(room().map { $0 + Float(i) * 0.0005 })) } }
    func testSettleIgnoresNewSlideLight() { var h = ready(); h.settle(); for _ in 0..<40 { XCTAssertFalse(h.feed(room().map { $0 + 0.2 })) } }
}
