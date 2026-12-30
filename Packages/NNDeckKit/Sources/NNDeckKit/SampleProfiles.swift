import Foundation

/// Các profile mẫu. Phím tắt là mặc định của từng ứng dụng trên macOS và đều sửa được trong Button Editor.
public enum SampleProfiles {
    private enum C { // màu theo nhóm chức năng
        static let neutral = "#2A2D34", blue = "#1F4E8C", green = "#1E6B45", red = "#8A2A2A", amber = "#8A5A12"
        static let purple = "#54368C", teal = "#17616B", pink = "#8A2F5E"
    }

    private static func b(_ title: String, _ symbol: String, _ color: String, _ actions: DeckAction..., hold: DeckAction? = nil,
                          confirm: Bool = false) -> DeckButton {
        DeckButton(title: title, icon: .symbol(symbol), color: color, actions: actions.map { ActionStep($0) },
                   longPress: hold.map { [ActionStep($0)] } ?? [], confirm: confirm)
    }
    private static func k(_ title: String, _ symbol: String, _ color: String, _ key: String, _ m: Modifiers = [],
                          hold: DeckAction? = nil) -> DeckButton {
        b(title, symbol, color, .hotkey(Hotkey(key, m)), hold: hold)
    }
    private static func app(_ title: String, _ symbol: String, _ color: String, _ bundle: String) -> DeckButton {
        b(title, symbol, color, .app(AppAction(.open, bundleID: bundle, name: title)))
    }
    private static func page(_ name: String, _ buttons: [DeckButton?]) -> Page {
        Page(name: name, buttons: buttons.enumerated().compactMap { i, b in var b = b; b?.slot = i; return b })
    }

    /// Bố cục mới cho những profile mẫu mà người dùng chưa từng sửa (phiên bản 1). Lightroom bị bỏ nếu Mac không cài.
    public static func redesigned(_ old: Profile) -> Profile? {
        guard old.version == 1, let new = [photography(), photoshop(), resolve(), videoEditing(), system(), daily()].first(where: { $0.name == old.name }) else { return nil }
        var p = old
        p.pages = new.pages; p.folders = new.folders
        return p
    }
    public static func isUnusedLightroom(_ p: Profile, installed: [AppInfo]) -> Bool {
        p.version == 1 && p.name == "LIGHTROOM" && !installed.isEmpty && !installed.contains { $0.bundleID.hasPrefix("com.adobe.Lightroom") }
    }

    public static func all() -> [Profile] {
        [photography(), tabs(), lightroom(), photoshop(), resolve(), videoEditing(), system(), daily(), custom()]
    }

    // Bố cục chung: hàng dưới cùng nằm ngay ngón cái nên dành cho nút bấm liên tục, hàng trên cùng cho nút hiếm dùng hoặc nguy hiểm.
    // Nút đi thành cặp (trước/sau, nhỏ/lớn, vào/ra) luôn ở hai bên của cùng một hàng.
    static func photography() -> Profile {
        Profile(name: "PHOTOGRAPHY", symbol: "camera.fill", accent: "#F2A33A", pages: [page("Luồng làm ảnh", [
            app("NX Studio", "1.circle.fill", C.amber, "jp.co.nikon.NX-Studio"), app("Capture One", "2.circle.fill", C.amber, "com.captureone.captureone16"),
            app("Bridge", "3.circle.fill", C.amber, "com.adobe.bridge"),
            app("Evoto", "4.circle.fill", C.pink, "com.cclian.Evoto"), app("Photoshop", "5.circle.fill", C.pink, "com.adobe.Photoshop"),
            b("Finder", "folder.fill", C.neutral, .system(.finder)),
            k("Đóng cửa sổ", "xmark", C.red, "w", .command), b("Chụp vùng", "crop", C.green, .system(.screenshotArea)),
            k("Lưu", "square.and.arrow.down.fill", C.green, "s", .command),
            k("Sao chép", "doc.on.doc.fill", C.neutral, "c", .command), k("Hoàn tác", "arrow.uturn.backward", C.neutral, "z", .command),
            k("Dán", "doc.on.clipboard.fill", C.neutral, "v", .command),
            k("Trước", "chevron.left", C.blue, "left"), k("Xem nhanh", "eye.fill", C.blue, "space"), k("Sau", "chevron.right", C.blue, "right"),
        ])])
    }

    static func lightroom() -> Profile {
        func star(_ n: Int) -> DeckButton { k("\(n) sao", "star.fill", C.amber, "\(n)") }
        return Profile(name: "LIGHTROOM", symbol: "slider.horizontal.3", accent: "#4CC3D9", pages: [
            page("Chọn ảnh", [
                k("Trước", "chevron.left", C.blue, "left"), k("Pick", "flag.fill", C.green, "p"), k("Sau", "chevron.right", C.blue, "right"),
                k("Reject", "flag.slash.fill", C.red, "x"), k("Bỏ cờ", "flag", C.neutral, "u"), k("0 sao", "star.slash", C.neutral, "0"),
                star(1), star(2), star(3), star(4), star(5),
                k("Loupe", "rectangle.fill", C.neutral, "e"), k("Grid", "square.grid.3x3.fill", C.neutral, "g"),
                k("So sánh", "rectangle.split.2x1.fill", C.neutral, "c"), k("Toàn màn hình", "arrow.up.left.and.arrow.down.right", C.purple, "f"),
            ]),
            page("Develop", [
                k("Develop", "slider.horizontal.3", C.teal, "d"), k("Before/After", "circle.lefthalf.filled", C.purple, "\\"),
                k("So 2 bên", "rectangle.split.2x1", C.purple, "y"),
                k("Copy Settings", "doc.on.doc.fill", C.blue, "c", [.command, .shift]),
                k("Paste Settings", "doc.on.clipboard.fill", C.blue, "v", [.command, .shift]),
                k("Như ảnh trước", "arrow.turn.up.left", C.blue, "v", [.command, .option]),
                k("Sync", "arrow.triangle.2.circlepath", C.blue, "s", [.command, .shift]),
                k("Crop", "crop", C.neutral, "r"), k("White Balance", "eyedropper", C.neutral, "w"),
                k("Masking", "circle.dashed", C.neutral, "w", .shift), k("Remove", "bandage.fill", C.neutral, "q"),
                k("Auto Tone", "wand.and.stars", C.green, "u", .command), k("Clipping", "exclamationmark.triangle.fill", C.amber, "j"),
                k("Hoàn tác", "arrow.uturn.backward", C.neutral, "z", .command), k("Reset", "arrow.counterclockwise", C.red, "r", [.command, .shift]),
            ]),
            page("Nhập/Xuất", [
                k("Import", "square.and.arrow.down.fill", C.green, "i", [.command, .shift]),
                k("Export", "square.and.arrow.up.fill", C.green, "e", [.command, .shift]),
                k("Export như trước", "square.and.arrow.up.on.square", C.green, "e", [.command, .option, .shift]),
                k("Sửa ở Photoshop", "paintbrush.fill", C.blue, "e", .command), k("Bản sao ảo", "plus.square.on.square", C.neutral, "'", .command),
                k("Library", "books.vertical.fill", C.neutral, "g"), k("Lights Out", "lightbulb.slash.fill", C.neutral, "l"),
                k("Ẩn panel", "sidebar.squares.left", C.neutral, "tab"), k("Ẩn hết panel", "rectangle.inset.filled", C.neutral, "tab", .shift),
            ]),
        ], linkedApp: "com.adobe.LightroomClassicCC7")
    }

    static func photoshop() -> Profile {
        Profile(name: "PHOTOSHOP", symbol: "paintbrush.fill", accent: "#3FA9F5", pages: [
            page("Retouch", [
                k("Export As", "square.and.arrow.up.fill", C.green, "w", [.command, .option, .shift]), k("Camera Raw", "camera.filters", C.teal, "a", [.command, .shift]),
                k("Save", "square.and.arrow.down.fill", C.green, "s", .command),
                k("Vừa màn hình", "arrow.up.left.and.down.right.magnifyingglass", C.neutral, "0", .command), k("100%", "1.magnifyingglass", C.neutral, "1", .command),
                b("Giữ để kéo", "hand.raised.fill", C.neutral, .hotkey(Hotkey("space", hold: true))),
                k("Nhân layer", "plus.square.on.square", C.purple, "j", .command),
                k("Gộp bản nổi", "square.3.layers.3d.down.right", C.purple, "e", [.command, .option, .shift]),
                k("Đảo mask", "circle.righthalf.filled", C.purple, "i", .command),
                k("Healing", "bandage.fill", C.blue, "j"), k("Clone", "square.on.circle", C.blue, "s"), k("Brush", "paintbrush.pointed.fill", C.blue, "b"),
                k("Cọ nhỏ", "minus.circle", C.neutral, "["), k("Undo", "arrow.uturn.backward", C.amber, "z", .command), k("Cọ lớn", "plus.circle", C.neutral, "]"),
            ]),
            page("Màu & layer", [
                k("Toàn màn hình", "arrow.up.left.and.arrow.down.right", C.neutral, "f"), k("Ẩn panel", "sidebar.squares.right", C.neutral, "tab"),
                k("Bỏ chọn", "square.dashed", C.neutral, "d", .command),
                k("Curves", "point.topleft.down.to.point.bottomright.curvepath", C.teal, "m", .command),
                k("Levels", "chart.bar.fill", C.teal, "l", .command), k("Hue/Sat", "paintpalette.fill", C.teal, "u", .command),
                k("Layer mới", "plus.square.fill", C.purple, "n", [.command, .shift]), k("Gộp layer", "square.stack.3d.down.forward.fill", C.purple, "e", .command),
                k("Ẩn/hiện layer", "eye.fill", C.purple, ",", .command),
                k("Dodge/Burn", "sun.max.fill", C.blue, "o"), k("Transform", "crop.rotate", C.blue, "t", .command), k("Đổi màu", "arrow.left.arrow.right", C.blue, "x"),
                k("Zoom −", "minus.magnifyingglass", C.neutral, "-", .command), k("Redo", "arrow.uturn.forward", C.amber, "z", [.command, .shift]),
                k("Zoom +", "plus.magnifyingglass", C.neutral, "=", .command),
            ]),
        ], linkedApp: "com.adobe.Photoshop")
    }

    static func resolve() -> Profile {
        // Phím tắt đối chiếu với DaVinci Resolve Manual (bản 21) đi kèm ứng dụng.
        let letters = ["A", "B", "C", "D", "E", "F", "G", "H"]
        let memories = letters.enumerated().map { i, l in
            k(i == 0 ? "CST · Mem A" : "Memory \(l)", "\(l.lowercased()).square.fill", C.purple, "\(i + 1)", .command,
              hold: .hotkey(Hotkey("\(i + 1)", .option)))
        }
        return Profile(name: "DAVINCI RESOLVE", symbol: "camera.filters", accent: "#FF6B4A", pages: [
            page("Color", [
                k("Reset node", "arrow.counterclockwise", C.red, "home", .shift), k("Grab Still", "camera.fill", C.green, "g", [.command, .option]), k("Wipe still", "rectangle.lefthalf.inset.filled", C.green, "w", .command),
                k("Outside", "circle.dashed.inset.filled", C.blue, "o", .option), k("Node + tròn", "circle.circle.fill", C.blue, "c", .option), k("Highlight", "highlighter", C.amber, "h", .shift),
                k("Serial", "arrow.right.square.fill", C.blue, "s", .option), k("Parallel", "square.split.1x2.fill", C.blue, "p", .option), k("Layer", "square.3.layers.3d", C.blue, "l", .option),
                k("Tắt mọi node", "circle.lefthalf.filled", C.amber, "d", .option), k("Bật/tắt node", "power", C.amber, "d", .command), k("Redo", "arrow.uturn.forward", C.neutral, "z", [.command, .shift]),
                k("Node trước", "chevron.left", C.neutral, ";", [.option, .shift]), k("Undo", "arrow.uturn.backward", C.neutral, "z", .command), k("Node sau", "chevron.right", C.neutral, "'", [.option, .shift]),
            ]),
            page("PowerGrade (giữ để lưu)", memories + [
                k("Version mới", "plus.rectangle.on.rectangle", C.green, "y", .command),
                k("Thử memory", "eye.fill", C.teal, "p", [.option, .shift]), k("Grade gốc", "clock.arrow.circlepath", C.teal, "o", [.option, .shift]),
                k("Highlight BW", "circle.righthalf.filled", C.amber, "h", [.option, .shift]),
                k("Viewer lớn", "arrow.up.left.and.arrow.down.right", C.neutral, "f", .shift),
                k("Save", "square.and.arrow.down.fill", C.green, "s", .command),
            ]),
            page("Edit", [
                k("Full Screen", "arrow.up.left.and.arrow.down.right", C.purple, "f", .command), k("Marker", "bookmark.fill", C.amber, "m"), k("Lưu", "square.and.arrow.down.fill", C.green, "s", .command),
                k("Zoom −", "minus.magnifyingglass", C.neutral, "-", .command), k("Vừa timeline", "arrow.left.and.right", C.neutral, "z", .shift), k("Zoom +", "plus.magnifyingglass", C.neutral, "=", .command),
                k("Undo", "arrow.uturn.backward", C.neutral, "z", .command), nil, k("Redo", "arrow.uturn.forward", C.neutral, "z", [.command, .shift]),
                k("In", "arrow.right.to.line", C.blue, "i"), k("Split Clip", "scissors", C.red, "\\", .command), k("Out", "arrow.left.to.line", C.blue, "o"),
                k("Lùi", "backward.fill", C.neutral, "j"), k("Play/Pause", "playpause.fill", C.green, "space"), k("Tiến", "forward.fill", C.neutral, "l"),
            ]),
            page("Trang làm việc", [
                k("Media", "photo.on.rectangle", C.neutral, "2", .shift), k("Cut", "scissors", C.neutral, "3", .shift),
                k("Edit", "timeline.selection", C.blue, "4", .shift), k("Fusion", "sparkles", C.purple, "5", .shift),
                k("Color", "paintpalette.fill", C.amber, "6", .shift), k("Fairlight", "waveform", C.teal, "7", .shift),
                k("Deliver", "shippingbox.fill", C.green, "8", .shift), k("Dự án", "folder.fill", C.neutral, "1", .shift),
                k("Cài đặt dự án", "gearshape.fill", C.neutral, "9", .shift),
            ]),
        ], linkedApp: "com.blackmagic-design.DaVinciResolve")
    }

    static func videoEditing() -> Profile {
        Profile(name: "VIDEO EDITING", symbol: "film.fill", accent: "#B06BFF", pages: [page("Premiere Pro", [
            k("Export", "square.and.arrow.up.fill", C.green, "m", .command), k("Phóng panel", "arrow.up.left.and.arrow.down.right", C.neutral, "`"),
            k("Save", "square.and.arrow.down.fill", C.green, "s", .command),
            k("Selection", "cursorarrow", C.neutral, "v"), k("Razor", "line.diagonal", C.neutral, "c"), k("Ripple", "arrow.left.and.right", C.neutral, "b"),
            k("Undo", "arrow.uturn.backward", C.amber, "z", .command), k("Marker", "bookmark.fill", C.teal, "m"), k("Redo", "arrow.uturn.forward", C.amber, "z", [.command, .shift]),
            k("In", "arrow.right.to.line", C.blue, "i"), k("Cắt", "scissors", C.red, "k", .command), k("Out", "arrow.left.to.line", C.blue, "o"),
            k("Lùi", "backward.fill", C.neutral, "j"), k("Play/Pause", "playpause.fill", C.green, "space"), k("Tiến", "forward.fill", C.neutral, "l"),
        ])], linkedApp: "com.adobe.PremierePro")
    }

    static func system() -> Profile {
        Profile(name: "SYSTEM CONTROL", symbol: "macstudio.fill", accent: "#5AD17A", pages: [page("Mac", [
            b("Dọn thùng rác", "trash.fill", C.red, .system(.emptyTrash)), b("Ngủ", "moon.fill", C.amber, .system(.sleep)),
            b("Khoá máy", "lock.fill", C.amber, .system(.lockScreen)),
            b("Activity Monitor", "waveform.path.ecg", C.neutral, .system(.activityMonitor)), b("Cài đặt", "gearshape.fill", C.neutral, .system(.systemSettings)),
            b("Finder", "folder.fill", C.neutral, .system(.finder)),
            b("Chụp màn hình", "camera.viewfinder", C.green, .system(.screenshotFull)), b("Chụp vùng", "crop", C.green, .system(.screenshotArea)),
            b("Tuỳ chọn chụp", "rectangle.dashed.badge.record", C.green, .system(.screenshotPanel)),
            b("Bài trước", "backward.end.fill", C.pink, .system(.previousTrack)), b("Phát/Dừng", "playpause.fill", C.pink, .system(.playPause)),
            b("Bài sau", "forward.end.fill", C.pink, .system(.nextTrack)),
            b("Âm lượng −", "speaker.wave.1.fill", C.blue, .system(.volumeDown)), b("Tắt tiếng", "speaker.slash.fill", C.red, .system(.mute)),
            b("Âm lượng +", "speaker.wave.3.fill", C.blue, .system(.volumeUp)),
        ])])
    }

    /// Chuyển tab trong ứng dụng đang ở phía trước (trình duyệt, Finder, Photoshop...) nên không gắn với ứng dụng nào.
    public static func tabs() -> Profile {
        Profile(name: "TAB", symbol: "rectangle.on.rectangle", accent: "#2FD3FF", pages: [page("Chuyển tab", [
            k("Tab trước", "arrow.left.square.fill", C.blue, "tab", [.control, .shift]),
            k("Tab sau", "arrow.right.square.fill", C.blue, "tab", .control),
            k("Tab mới", "plus.square.fill", C.green, "t", .command),
            k("Tab 1", "1.square.fill", C.teal, "1", .command), k("Tab 2", "2.square.fill", C.teal, "2", .command), k("Tab 3", "3.square.fill", C.teal, "3", .command),
            k("Tab 4", "4.square.fill", C.teal, "4", .command), k("Tab 5", "5.square.fill", C.teal, "5", .command), k("Tab 6", "6.square.fill", C.teal, "6", .command),
            k("Tab cuối", "arrow.right.to.line", C.teal, "9", .command),
            k("Đóng tab", "xmark.square.fill", C.red, "w", .command),
            k("Mở lại tab", "arrow.uturn.backward.square.fill", C.amber, "t", [.command, .shift]),
            k("Đổi cửa sổ", "macwindow.on.rectangle", C.purple, "`", .command),
            k("Đổi app", "square.on.square", C.purple, "tab", .command),
            k("Tải lại", "arrow.clockwise", C.neutral, "r", .command),
        ])])
    }

    static func daily() -> Profile {
        let phrases = Folder(name: "Mẫu câu", pages: [page("", [
            b("Chào (VN)", "text.bubble.fill", C.green, .text(TextAction("Chào anh/chị, em đã nhận được thông tin. Em sẽ phản hồi sớm nhất ạ."))),
            b("Chào (JP)", "text.bubble.fill", C.green, .text(TextAction("お世話になっております。よろしくお願いいたします。"))),
            b("Chào (EN)", "text.bubble.fill", C.green, .text(TextAction("Hi, thank you for your message. I will get back to you shortly."))),
            b("Ngày hôm nay", "calendar", C.amber, .text(TextAction("{{date}}"))),
        ])])
        return Profile(name: "DAILY WORK", symbol: "briefcase.fill", accent: "#4C8DFF", pages: [page("Hằng ngày", [
            b("Mail & lịch", "envelope.fill", C.purple, .web(WebAction(["https://mail.google.com", "https://calendar.google.com"]))),
            app("Notion", "note.text", C.neutral, "notion.id"), b("Mẫu câu", "text.bubble.fill", C.green, .navigate(.openFolder(phrases.id))),
            app("Zalo", "message.fill", C.blue, "com.vng.zalo"), app("Telegram", "paperplane.fill", C.blue, "ru.keepcoder.Telegram"), app("Chrome", "globe", C.blue, "com.google.Chrome"),
            app("Claude", "sparkles", C.teal, "com.anthropic.claudefordesktop"), app("ChatGPT", "bubble.left.and.bubble.right.fill", C.teal, "com.openai.codex"),
            b("Finder", "folder.fill", C.neutral, .system(.finder)),
            k("Spotlight", "magnifyingglass", C.neutral, "space", .command), b("Chụp vùng", "crop", C.green, .system(.screenshotArea)),
            k("Đổi app", "square.on.square", C.neutral, "tab", .command),
            k("Copy", "doc.on.doc.fill", C.neutral, "c", .command), k("Undo", "arrow.uturn.backward", C.amber, "z", .command), k("Paste", "doc.on.clipboard.fill", C.neutral, "v", .command),
        ])], folders: [phrases])
    }

    static func custom() -> Profile { Profile(name: "CUSTOM", symbol: "star.fill", accent: "#F25C8A") }
}
