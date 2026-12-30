import XCTest
@testable import NNDeckKit
#if canImport(AppKit)
import AppKit
#endif

final class ModelTests: XCTestCase {
    private func filled(_ n: Int, rows: Int = 5, columns: Int = 3) -> Profile {
        Profile(name: "T", rows: rows, columns: columns, pages: [Page(buttons: (0..<n).map { DeckButton(slot: $0, title: "\($0)") })])
    }

    func testMoveSwapsAndKeepsEveryButton() {
        var p = filled(3)
        let a = p.pages[0].buttons[0].id, b = p.pages[0].buttons[2].id
        p.moveButton(a, toPage: p.pages[0].id, slot: 2)
        XCTAssertEqual(p.button(a)?.slot, 2)
        XCTAssertEqual(p.button(b)?.slot, 0)
        p.moveButton(a, toPage: p.pages[0].id, slot: 9)
        XCTAssertEqual(p.button(a)?.slot, 9)
        p.pages.append(Page())
        p.moveButton(b, toPage: p.pages[1].id, slot: 4)
        XCTAssertEqual(p.pages[1].buttons.map(\.id), [b])
        XCTAssertEqual(p.allButtons.count, 3)
    }

    func testShrinkingGridNeverLosesButtons() {
        var p = filled(15)
        p.resizeGrid(rows: 2, columns: 2)
        XCTAssertEqual(p.allButtons.count, 15)
        XCTAssertTrue(p.allButtons.allSatisfy { $0.slot < 4 })
        for page in p.pages { XCTAssertEqual(Set(page.buttons.map(\.slot)).count, page.buttons.count) }
        XCTAssertEqual(p.pages.flatMap(\.buttons).compactMap { Int($0.title) }.sorted(), Array(0..<15))
    }

    func testDuplicateProfileRemapsFolders() throws {
        let f = Folder(name: "F", pages: [Page(buttons: [DeckButton(title: "x")])])
        let p = Profile(name: "P", pages: [Page(buttons: [DeckButton(actions: [ActionStep(.navigate(.openFolder(f.id)))])])], folders: [f])
        let q = p.duplicated(name: "Q")
        XCTAssertEqual(q.pages[0].buttons[0].folderID, q.folders[0].id)
        XCTAssertNotEqual(q.folders[0].id, f.id)
        XCTAssertTrue(Set(p.allButtons.map(\.id)).isDisjoint(with: q.allButtons.map(\.id)))
    }

    func testDuplicateFolderButtonIsIndependentAndDeletePrunes() throws {
        let f = Folder(name: "F", pages: [Page(buttons: [DeckButton(title: "x")])])
        var p = Profile(name: "P", pages: [Page(buttons: [DeckButton(actions: [ActionStep(.navigate(.openFolder(f.id)))])])], folders: [f])
        let copy = try XCTUnwrap(p.duplicateButton(p.pages[0].buttons[0].id, in: .root))
        XCTAssertEqual(p.folders.count, 2)
        p.deleteButton(copy)
        XCTAssertEqual(p.folders.map(\.id), [f.id])
        p.deleteButton(p.pages[0].buttons[0].id)
        XCTAssertTrue(p.folders.isEmpty)
    }

    func testEveryActionSurvivesJSON() throws {
        let actions: [DeckAction] = [
            .hotkey(Hotkey("i", [.command, .option], hold: true)), .text(TextAction("Xin chào 日本語", method: .paste, pressReturn: true)),
            .clipboard(.init(.set, text: "a")), .app(.init(.quit, bundleID: "x")), .web(.init(["https://a.b"])), .system(.emptyTrash), .wait(500),
            .menu(.init(["File", "Export"])), .appleScript(.init("beep")), .shortcut(.init("S")), .shell(.init("ls")),
            .midi(.init(.controlChange, channel: 2, number: 7, value: 9)), .http(.init(url: "https://x.y", headers: ["A": "B"], body: "{}")),
            .navigate(.profile(UUID())), .navigate(.nextPage)]
        for a in actions { XCTAssertEqual(try Wire.decode(DeckAction.self, Wire.encode(a)), a) }
    }

    func testFutureActionAndMissingFieldsArePreserved() throws {
        let json = #"{"name":"Cũ","pages":[{"buttons":[{"slot":1,"title":"N","actions":[{"action":{"type":"teleport","data":{"x":1,"y":["a",true,null]}}}]}]}]}"#
        let p = try Wire.decode(Profile.self, Data(json.utf8))
        XCTAssertEqual(p.rows, 5)
        let again = try Wire.decode(Profile.self, Wire.encode(p))
        XCTAssertEqual(again, p)
        guard case .unsupported("teleport", .object(let o)) = again.pages[0].buttons[0].actions[0].action else { return XCTFail() }
        XCTAssertEqual(o["y"], .array([.string("a"), .bool(true), .null]))
    }

    func testSamplesAreValid() {
        let all = SampleProfiles.all()
        XCTAssertEqual(all.map(\.name), ["PHOTOGRAPHY", "TAB", "LIGHTROOM", "PHOTOSHOP", "DAVINCI RESOLVE", "VIDEO EDITING", "SYSTEM CONTROL", "DAILY WORK", "CUSTOM"])
        for p in all {
            for page in p.allPages {
                XCTAssertLessThanOrEqual(page.buttons.count, 15, "\(p.name)/\(page.name)")
                XCTAssertEqual(Set(page.buttons.map(\.slot)).count, page.buttons.count)
            }
            for b in p.allButtons {
                XCTAssertFalse(b.actions.isEmpty, "\(p.name)/\(b.title)")
                for s in b.actions + b.longPress { if case .hotkey(let h) = s.action { XCTAssertNotNil(KeyTable.entry(h.key), h.key) } }
                #if canImport(AppKit)
                if case .symbol(let n) = b.icon { XCTAssertNotNil(NSImage(systemSymbolName: n, accessibilityDescription: nil), "Thiếu biểu tượng \(n)") }
                #endif
            }
        }
    }

    func testAssistantTextTools() {
        var s = SentenceSplitter()
        XCTAssertEqual(s.add("Ngoài trời 6.5 độ. Bạn nhớ"), ["Ngoài trời 6.5 độ."])
        XCTAssertEqual(s.add(" mặc ấm nhé! "), ["Bạn nhớ mặc ấm nhé!"])
        XCTAssertNil(s.finish())
        XCTAssertFalse(EchoFilter.isInterruption("ngoài trời đang sáu", whileSaying: "Ngoài trời đang sáu độ, bạn nhớ mặc ấm"))
        XCTAssertTrue(EchoFilter.isInterruption("thôi mở photoshop đi", whileSaying: "Ngoài trời đang sáu độ, bạn nhớ mặc ấm"))
    }

    func testRedesignOnlyTouchesUneditedProfiles() {
        var p = SampleProfiles.daily(); p.version = 1; p.pages = []
        XCTAssertEqual(SampleProfiles.redesigned(p)?.id, p.id); XCTAssertEqual(SampleProfiles.redesigned(p)?.pages.count, 1)
        p.version = 2
        XCTAssertNil(SampleProfiles.redesigned(p))
    }

    func testDictationKeepsTextAcrossPauses() {
        var t = DictationText()
        for s in ["xin", "xin chào", "Xin chào các bạn"] { t.update(s) }
        XCTAssertEqual(t.full, "Xin chào các bạn") // sửa lại câu đang nghe, không ghép đôi
        t.update("Xin chào các bạn.", utteranceEnded: true)
        t.update("hôm nay trời đẹp quá phải không")
        XCTAssertEqual(t.full, "Xin chào các bạn. hôm nay trời đẹp quá phải không")
        t.update("vâng") // iOS 18 có khi bỏ phần cũ mà không báo hết câu
        XCTAssertEqual(t.full, "Xin chào các bạn. hôm nay trời đẹp quá phải không vâng")
        t.commit(); t.update("tạm biệt")
        XCTAssertTrue(t.full.hasSuffix("vâng tạm biệt"))
        var r = DictationText(); r.update("tôi muốn mua"); r.update("tôi muốn"); XCTAssertEqual(r.full, "tôi muốn")
    }

    func testURLsAreLimitedToWeb() {
        XCTAssertEqual(WebAction.normalize("apple.com")?.absoluteString, "https://apple.com")
        XCTAssertNotNil(WebAction.normalize("http://192.168.0.2:8123/x"))
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "x-apple://a", "", "https://"] { XCTAssertNil(WebAction.normalize(bad), bad) }
    }

    func testReplicaConflictKeepsBothVersions() {
        var base = Profile(name: "A", version: 3)
        var r = ConfigReplica(config: DeckConfig(profiles: [base]))
        base.name = "Sửa trên iPhone"
        r.upsert(base)
        var server = Profile(id: base.id, name: "Sửa trên Mac", version: 4)
        r.merge(DeckConfig(profiles: [server]))
        XCTAssertEqual(r.config.profiles[0].name, "Sửa trên iPhone")
        XCTAssertNotNil(r.acknowledge(SaveResult(profileID: base.id, accepted: false, current: server, missingAssets: []), sent: r.config.profiles[0]))
        XCTAssertEqual(r.config.profiles.map(\.name), ["Sửa trên Mac", "Sửa trên iPhone (bản iPhone)"])
        XCTAssertEqual(r.dirty, [r.config.profiles[1].id])
        server.version = 5
    }

    func testViewFallsBackWhenTargetDisappears() {
        let p = Profile(name: "A"), c = DeckConfig(profiles: [p])
        XCTAssertEqual(ViewState(profileID: UUID(), folderPath: [UUID()], page: 9).validated(in: c), ViewState(profileID: p.id))
        XCTAssertEqual(ViewState(profileID: p.id, page: 9).validated(in: c).page, 0)
    }
}
