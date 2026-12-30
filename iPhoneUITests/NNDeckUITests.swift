import XCTest

/// Điều khiển app iPhone thật, nối với Mac Agent thật. Xem Tools/ui-test.sh để biết cách chạy.
final class NNDeckUITests: XCTestCase {
    static let env = ProcessInfo.processInfo.environment
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-autoSwitch", "NO"] // app người dùng đang mở trên Mac không được đổi profile giữa bài thử
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { if (testRun?.failureCount ?? 0) > 0 { shot("loi-" + String(name.split(separator: " ").last!.dropLast())) } }

    func shot(_ name: String) {
        guard let d = Self.env["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(d)/\(name).png"))
    }
    func el(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    /// Cuộn danh sách cho tới khi phần tử bấm được.
    func reveal(_ id: String) -> XCUIElement {
        for up in [true, true, true, false, false, false, false, false] {
            if el(id).exists, el(id).isHittable { break }
            let f = app.windows.firstMatch
            let a = f.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: up ? 0.6 : 0.4))
            let b = f.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: up ? 0.35 : 0.65))
            a.press(forDuration: 0.05, thenDragTo: b)
        }
        return wait(id)
    }
    @discardableResult func wait(_ id: String, _ t: Double = 6) -> XCUIElement {
        let e = el(id)
        XCTAssertTrue(e.waitForExistence(timeout: t), "Không thấy \(id)")
        return e
    }
    func waitUntil(_ what: String, _ t: Double = 8, _ ok: () -> Bool) {
        let end = Date().addingTimeInterval(t)
        while !ok() { if Date() > end { return XCTFail("Hết giờ: \(what)") }; usleep(100_000) }
    }
    func online() {
        if !el("status").waitForExistence(timeout: 2), el("manual-ip").exists { pairNow() }; waitUntil("Online", 12) { self.el("status").exists && self.el("status").label == "Online" } }
    /// Số yêu cầu mà máy chủ thử đã nhận: bằng chứng Mac đã chạy action thật.
    func hits(_ tag: String) -> Int {
        let s = (try? String(contentsOfFile: Self.env["HITS"]!, encoding: .utf8)) ?? ""
        return s.split(separator: "\n").filter { $0 == tag }.count
    }
    func type(_ s: String, into e: XCUIElement) {
        e.tap()
        if let v = e.value as? String, !v.isEmpty { e.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: v.count)) }
        e.typeText(s)
    }

    func pairNow() {
        wait("manual-ip").tap()
        type(Self.env["AGENT_HOST"]!, into: wait("ip-host"))
        type(Self.env["AGENT_PORT"]!, into: el("ip-port"))
        app.buttons["Tiếp"].tap()
        wait("pin").typeText((try? String(contentsOfFile: Self.env["PIN_FILE"]!, encoding: .utf8)) ?? "")
    }

    func test1_PairWithPIN() throws {
        app.launchArguments = ["-reset"]
        addUIInterruptionMonitor(withDescription: "Mạng cục bộ") { a in a.buttons.element(boundBy: a.buttons.count - 1).tap(); return true }
        app.launch()
        shot("01-ket-noi")
        wait("manual-ip").tap()
        type(Self.env["AGENT_HOST"]!, into: wait("ip-host"))
        type(Self.env["AGENT_PORT"]!, into: el("ip-port"))
        app.buttons["Tiếp"].tap()
        let pin = try String(contentsOfFile: Self.env["PIN_FILE"]!, encoding: .utf8)
        let field = wait("pin")
        field.typeText(pin == "111111" ? "222222" : "111111")
        XCTAssertTrue(app.staticTexts["Mã PIN không đúng."].waitForExistence(timeout: 6))
        shot("02-sai-pin")
        field.typeText(pin)
        online()
        shot("03-chinh")
    }

    func test2_ProfilesPagesFolders() {
        app.launch()
        online()
        wait("profile-DAVINCI RESOLVE").tap()
        wait("key-Serial")
        XCTAssertEqual(wait("page-indicator").label, "Trang 1 trên 4")
        app.swipeLeft()
        waitUntil("trang 2") { self.el("page-indicator").label == "Trang 2 trên 4" }
        el("page-next").tap()
        waitUntil("trang 3") { self.el("page-indicator").label == "Trang 3 trên 4" }
        app.swipeRight()
        waitUntil("về trang 2") { self.el("page-indicator").label == "Trang 2 trên 4" }
        shot("04-develop")
        for n in ["VIDEO EDITING", "SYSTEM CONTROL"] where el("profile-\(n)").isHittable { el("profile-\(n)").tap(); usleep(500_000) }
        el("profile-DAILY WORK").tap()
        wait("key-Mẫu câu").tap()
        wait("key-Chào (JP)")
        shot("05-thu-muc")
        el("back").tap()
        wait("key-Mẫu câu")
        el("profile-DAVINCI RESOLVE").tap()
        wait("key-Serial")
        shot("06-resolve")
        XCUIDevice.shared.orientation = .landscapeLeft
        usleep(900_000)
        XCTAssertTrue(el("key-Serial").isHittable && el("key-Reset node").isHittable)
        shot("07-ngang")
        XCUIDevice.shared.orientation = .portrait
        // Đóng hẳn rồi mở lại: vẫn ở đúng profile.
        app.terminate()
        app.launch()
        wait("key-Serial")
        online()
    }

    func addHTTP(_ tag: String) {
        reveal("add-action").tap()
        wait("type-Phím tắt")
        reveal("type-HTTP / Webhook").tap()
        let url = app.textFields["https://"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        url.tap()
        url.typeText("\(Self.env["HIT_URL"]!)/\(tag)")
        app.navigationBars.buttons.firstMatch.tap()
    }

    func test3_CreateButtonAndRunMultiAction() {
        app.launch()
        online()
        // CUSTOM nằm ngoài mép phải của thanh profile: cuộn ngang trước.
        wait("profile-DAVINCI RESOLVE").swipeLeft()
        usleep(600_000)
        el("profile-CUSTOM").tap()
        wait("empty-0").press(forDuration: 0.9)
        type("Gọi thử", into: wait("button-title"))
        shot("08-sua-nut")
        addHTTP("mot")
        addHTTP("hai")
        shot("09-multi-action")
        el("editor-done").tap()
        let key = wait("key-Gọi thử")
        usleep(700_000)
        key.tap()
        waitUntil("Mac chạy cả chuỗi") { self.hits("mot") == 1 && self.hits("hai") == 1 }
        shot("10-da-chay")
        // Kéo thả sang ô khác rồi nhân bản và xoá.
        el("edit").tap()
        wait("editkey-Gọi thử").press(forDuration: 0.6, thenDragTo: el("empty-7"), withVelocity: .slow, thenHoldForDuration: 0.4)
        waitUntil("nút đã rời ô 0") { self.el("empty-0").exists }
        shot("11-che-do-sua")
        el("editkey-Gọi thử").tap()
        wait("button-title")
        app.swipeUp(); app.swipeUp()
        if !app.buttons["Nhân bản nút"].isHittable { app.swipeUp() }
        app.buttons["Nhân bản nút"].tap()
        waitUntil("có 2 nút") { self.app.descendants(matching: .any).matching(identifier: "editkey-Gọi thử").count >= 2 }
        el("edit").tap()
    }

    func test4_PersistsAndSettings() {
        app.launch()
        online()
        wait("key-Gọi thử").tap()
        waitUntil("chạy sau khi mở lại") { self.hits("hai") >= 2 }
        el("tab-settings").tap()
        shot("12-cai-dat")
        wait("diagnostics").tap()
        wait("latency")
        usleep(1_800_000)
        shot("13-chan-doan")
    }

    /// Mọi chế độ RGB, tuỳ chọn còn sau khi mở lại, nút vẫn chạy thật, yêu thích, chiều ngang.
    /// Chép bản mới đè lên app Mac đang chạy, bấm Khởi động lại trên iPhone, rồi iPhone tự nối lại.
    func test9_RestartAgentForUpdate() {
        app.launch()
        online()
        XCTAssertFalse(el("restart-agent").exists)
        try? Data().write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["SWAP"]!))
        let b = el("restart-agent")
        XCTAssertTrue(b.waitForExistence(timeout: 20))
        shot("70-ban-moi")
        b.tap()
        waitUntil("nối lại với bản mới", 30) { !b.exists && self.el("input-shortcuts").exists }
        sleep(4)
        XCTAssertFalse(b.exists)
        shot("71-da-khoi-dong-lai")
    }

    /// Mọi tab khi máy ngang, ở cả hai chiều xoay.
    func testA_Landscape() {
        app.launch()
        online()
        el("profile-PHOTOGRAPHY").tap()
        for (tag, o) in [("trai", UIDeviceOrientation.landscapeLeft), ("phai", .landscapeRight)] {
            XCUIDevice.shared.orientation = o
            sleep(2)
            let screen = app.windows.firstMatch.frame
            XCTAssertGreaterThan(screen.width, screen.height)
            let keys = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'key-'")).allElementsBoundByIndex.map(\.frame)
            XCTAssertGreaterThanOrEqual(keys.count, 15)
            for k in keys.prefix(15) {
                XCTAssertGreaterThan(k.height, 108); XCTAssertGreaterThan(k.width, 118); XCTAssertLessThan(k.width / k.height, 1.11)
                XCTAssertGreaterThan(k.minX, 47); XCTAssertLessThan(k.maxX, screen.width - 47)
            }
            for id in ["tab-deck", "tab-settings", "edit", "input-shortcuts", "profile-menu", "status"] { XCTAssertTrue(el(id).isHittable, id) }
            shot("80-ngang-\(tag)-deck")
        }
        el("edit").tap(); sleep(1); shot("81-ngang-sua")
        el("editkey-Evoto").tap(); wait("button-title"); sleep(1); shot("82-ngang-sua-nut")
        el("editor-done").tap(); sleep(1); el("edit").tap()
        for t in ["assistant", "running", "profiles", "favorites", "settings"] { wait("tab-\(t)").tap(); sleep(3); shot("83-ngang-\(t)") }
        el("tab-running").tap(); wait("app-search").tap(); app.typeText("photo"); sleep(1); shot("84-ngang-tim"); app.typeText("\n")
        el("tab-assistant").tap()
        if el("talk").waitForExistence(timeout: 5) {
            waitUntil("trợ lý sẵn sàng", 25) { self.el("talk").isEnabled }
            el("talk").tap(); wait("talk-text").tap(); app.typeText("Xin chao\n")
            waitUntil("trả lời", 60) { self.el("replied").exists }
            shot("85-ngang-tro-chuyen"); el("talk-text").tap(); sleep(1); shot("86-ngang-ban-phim")
            app.typeText("\n"); app.buttons["Kết thúc"].tap(); wait("talk-home").tap()
        }
        wait("open-claude").tap(); sleep(4); shot("87-ngang-claude")
        wait("claude-speak").tap()
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<2 { let ok = board.alerts.buttons.element(boundBy: 1); if ok.waitForExistence(timeout: 3) { ok.tap() } }
        wait("dictation-text"); sleep(1); shot("88-ngang-noi")
        el("dictation-text").tap(); el("dictation-text").typeText("Xin chao"); shot("89-ngang-noi-phim")
        // Xoay máy không được làm mất bảng đang mở và chữ đã gõ.
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        XCTAssertTrue((el("dictation-text").value as? String ?? "").contains("Xin chao"))
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1); app.buttons["Huỷ"].tap(); wait("claude-close").tap()
        wait("tab-deck").tap()
        // Đổi profile và trang ngay trên thanh bên phải.
        el("profile-menu").tap(); app.buttons["DAVINCI RESOLVE"].tap()
        waitUntil("đổi profile") { (self.el("profile-menu").value as? String) == "DAVINCI RESOLVE" }
        XCTAssertTrue(wait("page-indicator").label.hasPrefix("Trang 1")); el("page-indicator").tap()
        waitUntil("sang trang 2") { self.el("page-indicator").label.hasPrefix("Trang 2") }
        sleep(1); shot("92-ngang-resolve")
        XCTAssertFalse(el("input-speak").exists); XCTAssertFalse(el("input-photo").exists)
        wait("input-shortcuts").tap(); sleep(3); shot("90-ngang-phim-tat"); app.buttons["Xong"].tap()
        XCUIDevice.shared.orientation = .portrait
        sleep(2); shot("91-doc-tro-lai")
    }

    func testD_CustomKeys() {
        app.launch()
        online()
        el("tab-settings").tap(); wait("custom-keys").tap()
        let before = hits("rieng")
        wait("new-key").tap(); wait("pic-photo"); shot("B0-phim-moi")
        el("pic-photo").tap()
        let img = app.images.matching(NSPredicate(format: "identifier BEGINSWITH 'PXGGridLayout'")).element(boundBy: 1)
        XCTAssertTrue(img.waitForExistence(timeout: 20))
        img.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
        wait("crop", 15).pinch(withScale: 1.6, velocity: 1); sleep(1); shot("B1-can-anh")
        el("crop-done").tap()
        waitUntil("đóng bảng căn ảnh") { !self.el("crop").exists }
        addHTTP("rieng"); sleep(1); shot("B2-da-gan")
        type("Phím riêng", into: reveal("button-title"))
        el("editor-done").tap()
        wait("customkey-Phím riêng"); sleep(1); XCTAssertTrue(el("customkey-Phím riêng").isHittable); shot("B3-danh-sach")
        // Còn nguyên sau khi mở lại, và chạy thật trên Mac.
        app.terminate(); app.launch(); online()
        for _ in 0..<6 where !el("key-Phím riêng").exists || !el("key-Phím riêng").isHittable { if el("page-next").exists { el("page-next").tap(); sleep(1) } }
        shot("B4-tren-deck")
        wait("key-Phím riêng").tap()
        waitUntil("Mac chạy") { self.hits("rieng") == before + 1 }
    }

    func testC_RestAfter30s() {
        app.launch()
        online()
        el("tab-deck").tap()
        let t = Date()
        wait("rest", 45)
        XCTAssertEqual(Date().timeIntervalSince(t), 30, accuracy: 6)
        el("rest").tap()
    }

    func testB_RestScreen() {
        app.launchArguments += ["-restAfter", "6", "-restSlide", "4", "-restShuffle", "NO"]
        app.launch()
        online()
        el("profile-PHOTOGRAPHY").tap()
        // Chạm đều thì không nghỉ.
        for _ in 0..<4 { sleep(3); el("profile-PHOTOGRAPHY").tap(); XCTAssertFalse(el("rest").exists) }
        wait("rest", 15); sleep(2); shot("A0-nghi-chua-co-anh")
        // Chạm đúng chỗ một phím: chỉ thoát, không chạy phím.
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
        waitUntil("thoát nghỉ", 5) { !self.el("rest").exists }
        sleep(1); XCTAssertFalse(el("toast").exists); XCTAssertTrue(el("profile-PHOTOGRAPHY").isHittable)
        el("tab-settings").tap(); wait("rest-settings").tap(); wait("rest-add").tap()
        let imgs = app.images.matching(NSPredicate(format: "identifier BEGINSWITH 'PXGGridLayout'"))
        XCTAssertTrue(imgs.element(boundBy: 0).waitForExistence(timeout: 20))
        for i in 0..<3 { imgs.element(boundBy: i).coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap() }
        sleep(1); app.coordinate(withNormalizedOffset: .init(dx: 0.94, dy: 0.165)).tap()
        waitUntil("chép ảnh", 20) { self.app.buttons.matching(identifier: "rest-remove").count == 3 || self.el("rest").exists }
        if el("rest").exists { el("rest").tap(); sleep(1) }
        shot("A1-cai-dat-nghi")
        wait("rest-preview").tap(); wait("rest"); sleep(3); shot("A2-nghi-doc")
        waitUntil("sang ảnh khác", 12) { (self.el("rest").value as? String) == "Ảnh 2" }
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(3); shot("A3-nghi-ngang")
        XCTAssertTrue(el("rest").exists)
        el("rest").tap(); XCUIDevice.shared.orientation = .portrait; sleep(1)
        waitUntil("thoát nghỉ", 5) { !self.el("rest").exists }
    }

    func test8_Assistant() {
        app.launch()
        online()
        wait("tab-assistant").tap()
        waitUntil("số liệu Mac") { self.app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Nhiệt độ chip'")).count > 0 || self.app.otherElements.containing(NSPredicate(format: "label CONTAINS 'Nhiệt độ chip'")).count > 0 }
        shot("60-tro-ly")
        let allow = el("weather-allow")
        if allow.exists {
            allow.tap()
            let ok = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons.element(boundBy: 1)
            if ok.waitForExistence(timeout: 5) { ok.tap() }
        }
        _ = el("assistant-weather").waitForExistence(timeout: 15)
        shot("61-thoi-tiet")
        // Trò chuyện bằng chữ với mô hình thật trên Mac (máy mô phỏng không có mic).
        let talk = wait("talk")
        waitUntil("trợ lý sẵn sàng", 25) { talk.isEnabled }
        talk.tap()
        let box = wait("talk-text")
        for (i, q) in ["Minh ten la Nam. Ngoai troi bao nhieu do?", "Minh ten gi nhi?"].enumerated() {
            box.tap(); box.typeText(q + "\n")
            waitUntil("trợ lý trả lời \(i)", 60) { self.app.descendants(matching: .any).matching(identifier: "replied").count > i && self.el("talk-status").label.hasPrefix("Gõ") }
        }
        shot("62-tro-chuyen")
        app.buttons["Kết thúc"].tap()
        wait("talk-home").tap()
        wait("talk")
        el("tab-running").tap()
        wait("app-search")
        sleep(3)
        shot("63-ung-dung")
        el("app-search").tap(); el("app-search").typeText("photo")
        sleep(1)
        shot("64-tim-app")
        app.typeText("\n")
        el("tab-deck").tap()
        wait("input-shortcuts").tap()
        sleep(4)
        shot("65-phim-tat")
    }

    /// Chuyển sang Finder thật trên Mac rồi trở lại ứng dụng ban đầu. Trạng thái chọn là do Mac báo về.
    func test6_RunningApps() {
        app.launch()
        online()
        wait("tab-running").tap()
        let finder = wait("running-Finder")
        let tiles = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'running-'"))
        func front() -> String? { tiles.allElementsBoundByIndex.first { $0.isSelected }?.identifier }
        waitUntil("có ứng dụng phía trước") { front() != nil }
        let before = front()!
        usleep(700_000)
        shot("40-dang-mo")
        finder.tap()
        sleep(4) // qua ít nhất một lần Mac gửi lại danh sách
        XCTAssertEqual(front(), "running-Finder")
        shot("41-da-chuyen")
        el(before).tap()
        sleep(4)
        XCTAssertEqual(front(), before)
    }

    func test5_RGBAndFavorites() {
        app.launch()
        online()
        el("tab-settings").tap()
        wait("rgb-settings").tap()
        for (i, m) in ["Nhịp thở", "Một màu", "Hai màu", "Phản ứng", "Tắt", "Cầu vồng"].enumerated() {
            wait("rgb-mode").tap()
            let item = app.buttons[m].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 4), m)
            item.tap()
            waitUntil("chọn \(m)") { "\(self.el("rgb-mode").label) \(self.el("rgb-mode").value ?? "")".contains(m) }
            usleep(500_000)
            shot("2\(i)-rgb-\(m)")
        }
        wait("rgb-mode").tap()
        app.buttons["Phản ứng"].firstMatch.tap()
        el("rgb-speed").adjust(toNormalizedSliderPosition: 0.9)
        usleep(400_000)
        app.terminate()
        app.launch()
        online()
        el("tab-settings").tap()
        wait("rgb-settings").tap()
        waitUntil("chế độ được nhớ") { "\(self.el("rgb-mode").label) \(self.el("rgb-mode").value ?? "")".contains("Phản ứng") }
        el("tab-deck").tap()
        // Yêu thích: thêm nút có action thật rồi chạy từ đó.
        wait("profile-DAVINCI RESOLVE").swipeLeft()
        usleep(600_000)
        el("profile-CUSTOM").tap()
        if !el("key-Gọi thử").waitForExistence(timeout: 2) {
            wait("empty-0").press(forDuration: 0.9)
            type("Gọi thử", into: wait("button-title"))
            addHTTP("yeuthich")
            el("editor-done").tap()
        }
        usleep(700_000)
        let before = hits("mot") + hits("yeuthich")
        el("edit").tap()
        wait("editkey-Gọi thử").press(forDuration: 1.1)
        let add = app.buttons["Thêm vào yêu thích"]
        XCTAssertTrue(add.waitForExistence(timeout: 4)); add.tap()
        usleep(600_000)
        el("edit").tap()
        wait("tab-favorites").tap()
        wait("key-Gọi thử").tap()
        shot("26-yeu-thich")
        waitUntil("nút yêu thích chạy thật") { self.hits("mot") + self.hits("yeuthich") > before }
        el("tab-profiles").tap()
        wait("pick-PHOTOGRAPHY")
        shot("27-profile")
        el("pick-PHOTOGRAPHY").tap()
        wait("key-Evoto")
        XCUIDevice.shared.orientation = .landscapeLeft
        usleep(900_000)
        shot("28-ngang-trai")
        XCUIDevice.shared.orientation = .landscapeRight
        usleep(900_000)
        shot("29-ngang-phai")
        for k in ["NX Studio", "Đóng cửa sổ"] { XCTAssertTrue(el("key-\(k)").isHittable, k) }
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.press(.home)
        usleep(1_500_000)
        app.activate()
        online()
    }
}
