import NNDeckKit
import SwiftUI

extension DeckAction {
    var title: String {
        switch self {
        case .hotkey: "Phím tắt"
        case .text: "Gõ văn bản"
        case .clipboard: "Clipboard"
        case .app: "Ứng dụng"
        case .web: "Website"
        case .system: "Hệ thống"
        case .wait: "Chờ"
        case .menu: "Bấm menu"
        case .appleScript: "AppleScript"
        case .shortcut: "Shortcut của macOS"
        case .shell: "Lệnh Shell"
        case .midi: "MIDI"
        case .http: "HTTP / Webhook"
        case .navigate: "Điều hướng"
        case .unsupported(let t, _): "Không hỗ trợ (\(t))"
        }
    }
    var icon: String {
        switch self {
        case .hotkey: "keyboard.fill"
        case .text: "text.cursor"
        case .clipboard: "doc.on.clipboard.fill"
        case .app: "app.fill"
        case .web: "globe"
        case .system(let s): s.icon
        case .wait: "clock.fill"
        case .menu: "filemenu.and.selection"
        case .appleScript: "applescript.fill"
        case .shortcut: "square.2.layers.3d.fill"
        case .shell: "terminal.fill"
        case .midi: "pianokeys"
        case .http: "network"
        case .navigate(let n): if case .openFolder = n { "folder.fill" } else { "arrow.right.square.fill" }
        case .unsupported: "questionmark.square.dashed"
        }
    }
    func summary(_ p: Profile?, _ c: DeckConfig) -> String {
        switch self {
        case .hotkey(let h): return h.display + (h.hold ? " (giữ)" : "")
        case .text(let t): return t.text.isEmpty ? "Chưa có nội dung" : t.text
        case .clipboard(let x): return x.op.label
        case .app(let a): return a.op.label + " " + (a.name.isEmpty ? a.bundleID : a.name)
        case .web(let w): return w.urls.joined(separator: ", ")
        case .system(let s): return s.label
        case .wait(let ms): return "\(ms) ms"
        case .menu(let m): return m.path.joined(separator: " › ")
        case .appleScript(let s), .shell(let s): return s.source
        case .shortcut(let s): return s.name
        case .midi(let m): return "Kênh \(m.channel) · \(m.number) · \(m.value)"
        case .http(let h): return "\(h.method) \(h.url)"
        case .navigate(let n):
            switch n {
            case .nextPage: return "Trang sau"
            case .previousPage: return "Trang trước"
            case .back: return "Quay lại"
            case .page(let i): return "Tới trang \(i + 1)"
            case .profile(let id): return "Profile " + (c.profile(id)?.name ?? "đã xoá")
            case .openFolder(let id): return "Mở " + (p?.folders.first { $0.id == id }?.name ?? "thư mục đã xoá")
            }
        case .unsupported: return "Cần cập nhật ứng dụng"
        }
    }
}

extension ClipboardAction.Op {
    var label: String {
        switch self { case .copy: "Copy vùng chọn"; case .cut: "Cut vùng chọn"; case .paste: "Paste"; case .pastePlain: "Paste không định dạng"; case .set: "Đặt nội dung clipboard"; case .clear: "Xoá clipboard" }
    }
}
extension AppAction.Op {
    var label: String { switch self { case .open: "Mở"; case .activate: "Chuyển sang"; case .hide: "Ẩn"; case .quit: "Đóng"; case .forceQuit: "Buộc đóng" } }
}
extension MIDIAction.Kind {
    var label: String { switch self { case .note: "Note"; case .controlChange: "Control Change"; case .programChange: "Program Change" } }
}
extension SystemCommand {
    var label: String {
        switch self {
        case .volumeUp: "Tăng âm lượng"; case .volumeDown: "Giảm âm lượng"; case .mute: "Tắt/bật tiếng"
        case .playPause: "Phát / Dừng"; case .nextTrack: "Bài sau"; case .previousTrack: "Bài trước"
        case .screenshotFull: "Chụp toàn màn hình"; case .screenshotArea: "Chụp một vùng"; case .screenshotPanel: "Bảng chụp màn hình"
        case .lockScreen: "Khoá màn hình"; case .displaySleep: "Tắt màn hình"; case .sleep: "Ngủ"; case .emptyTrash: "Dọn thùng rác (có xác nhận)"
        case .missionControl: "Mission Control"; case .showDesktop: "Hiện Desktop"
        case .activityMonitor: "Mở Activity Monitor"; case .finder: "Mở Finder"; case .systemSettings: "Mở System Settings"
        }
    }
    var icon: String {
        switch self {
        case .volumeUp: "speaker.wave.3.fill"; case .volumeDown: "speaker.wave.1.fill"; case .mute: "speaker.slash.fill"
        case .playPause: "playpause.fill"; case .nextTrack: "forward.end.fill"; case .previousTrack: "backward.end.fill"
        case .screenshotFull: "camera.viewfinder"; case .screenshotArea: "crop"; case .screenshotPanel: "rectangle.dashed.badge.record"
        case .lockScreen: "lock.fill"; case .displaySleep: "display"; case .sleep: "moon.fill"; case .emptyTrash: "trash.fill"
        case .missionControl: "rectangle.3.group.fill"; case .showDesktop: "menubar.dock.rectangle"
        case .activityMonitor: "waveform.path.ecg"; case .finder: "folder.fill"; case .systemSettings: "gearshape.fill"
        }
    }
}

struct ActionTypePicker: View {
    let pick: (DeckAction) -> Void
    @Environment(\.dismiss) private var dismiss

    private static let groups: [(String, [(DeckAction, String)])] = [
        ("Cơ bản", [(.hotkey(Hotkey("")), "Gửi tổ hợp phím"), (.text(TextAction("")), "Gõ chữ, mẫu văn bản, tiếng Việt, Nhật, Anh"), (.clipboard(.init(.paste)), "Copy, paste, đặt nội dung"),
                    (.app(AppAction()), "Mở, chuyển, đóng ứng dụng"), (.web(WebAction([""])), "Mở một hoặc nhiều trang"), (.system(.playPause), "Âm lượng, nhạc, chụp màn hình, khoá máy")]),
        ("Trong NN Deck", [(.navigate(.openFolder(UUID())), "Tạo thư mục nút con"), (.navigate(.nextPage), "Chuyển trang hoặc profile"), (.wait(1000), "Nghỉ giữa các bước")]),
        ("Nâng cao", [(.menu(MenuAction([])), "Bấm mục trong thanh menu của ứng dụng"), (.shortcut(ShortcutAction("")), "Chạy Shortcut đã tạo trên Mac"), (.http(HTTPAction()), "Gọi webhook"), (.midi(MIDIAction()), "Gửi MIDI qua cổng ảo"),
                      (.appleScript(ScriptAction("")), "Phải duyệt trên Mac"), (.shell(ScriptAction("")), "Phải duyệt trên Mac")]),
    ]

    var body: some View {
        NavigationStack {
            List {
                ForEach(Self.groups, id: \.0) { g in
                    Section(g.0) {
                        ForEach(Array(g.1.enumerated()), id: \.offset) { _, x in
                            let folder: Bool = { if case .navigate(.openFolder) = x.0 { return true } else { return false } }()
                            Button { pick(x.0); dismiss() } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: x.0.icon).font(.title3).frame(width: 30).foregroundStyle(Theme.accent)
                                    VStack(alignment: .leading) { Text(folder ? "Thư mục" : x.0.title).foregroundStyle(.white); Text(x.1).font(.caption).foregroundStyle(.secondary) }
                                }
                            }.accessibilityIdentifier("type-\(folder ? "Thư mục" : x.0.title)")
                        }
                    }
                }
            }
            .navigationTitle("Thêm action").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } } }
        }
    }
}

struct ActionEditorView: View {
    @Binding var step: ActionStep
    let profileID: UUID
    @Environment(DeckClient.self) private var client
    @State private var pickApp = false

    /// Binding tới dữ liệu bên trong một case của `DeckAction`.
    private func bind<T>(_ value: T, _ wrap: @escaping (T) -> DeckAction) -> Binding<T> { .init(get: { value }, set: { step.action = wrap($0) }) }

    var body: some View {
        Form {
            switch step.action {
            case .hotkey(let h): HotkeyEditor(hotkey: bind(h) { .hotkey($0) })
            case .text(let t): text(bind(t) { .text($0) })
            case .clipboard(let c): clipboard(bind(c) { .clipboard($0) })
            case .app(let a): app(bind(a) { .app($0) })
            case .web(let w): web(bind(w) { .web($0) })
            case .system(let s): system(s)
            case .wait(let ms): Section("Thời gian chờ") { DelayField(ms: bind(ms) { .wait($0) }) }
            case .menu(let m): menu(m)
            case .appleScript(let s): script(bind(s) { .appleScript($0) }, "tell application \"Finder\" to activate")
            case .shell(let s): script(bind(s) { .shell($0) }, "open ~/Desktop")
            case .shortcut(let s): shortcut(s)
            case .midi(let m): midi(bind(m) { .midi($0) })
            case .http(let h): http(bind(h) { .http($0) })
            case .navigate(let n): navigation(n)
            case .unsupported: Text("Action này được tạo bằng phiên bản mới hơn. Nội dung được giữ nguyên.")
            }
            if case .wait = step.action {} else {
                Section { DelayField(ms: $step.delayMs) } header: { Text("Chờ trước khi chạy") }
            }
        }
        .navigationTitle(step.action.title).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $pickApp) {
            AppPicker { p in if case .app(var a) = step.action { a.bundleID = p.bundleID; a.name = p.name; a.path = ""; step.action = .app(a) } }
        }
    }

    @ViewBuilder private func text(_ t: Binding<TextAction>) -> some View {
        Section {
            TextEditor(text: t.text).frame(minHeight: 130).accessibilityIdentifier("text-content")
        } header: { Text("Nội dung") } footer: { Text("Có thể chèn {{date}}, {{isodate}}, {{time}} hoặc {{clipboard}}.") }
        Section {
            Picker("Cách nhập", selection: t.method) { Text("Gõ từng ký tự").tag(TextAction.Method.type); Text("Dán (nhanh)").tag(TextAction.Method.paste) }
            Toggle("Bấm Return sau khi gõ", isOn: t.pressReturn)
        } footer: { Text("Với đoạn dài, nên chọn Dán. Clipboard cũ được trả lại sau khi dán.") }
    }

    @ViewBuilder private func clipboard(_ c: Binding<ClipboardAction>) -> some View {
        Section { Picker("Thao tác", selection: c.op) { ForEach(ClipboardAction.Op.allCases, id: \.self) { Text($0.label).tag($0) } } }
        if c.wrappedValue.op == .set { Section("Nội dung") { TextEditor(text: c.text).frame(minHeight: 100) } }
    }

    @ViewBuilder private func app(_ a: Binding<AppAction>) -> some View {
        Section {
            Picker("Thao tác", selection: a.op) { ForEach(AppAction.Op.allCases, id: \.self) { Text($0.label).tag($0) } }
            Button { pickApp = true } label: { LabeledContent("Ứng dụng", value: a.wrappedValue.name.isEmpty ? "Chọn…" : a.wrappedValue.name) }.foregroundStyle(.primary).accessibilityIdentifier("choose-app")
        }
        Section { TextField("/Applications/Ví dụ.app", text: a.path).autocorrectionDisabled().textInputAutocapitalization(.never) } header: { Text("Hoặc theo đường dẫn") } footer: { Text("Khi có đường dẫn, NN Deck dùng đúng ứng dụng ở đó thay cho lựa chọn trên.") }
    }

    @ViewBuilder private func web(_ w: Binding<WebAction>) -> some View {
        Section {
            ForEach(w.wrappedValue.urls.indices, id: \.self) { i in
                HStack {
                    TextField("https://", text: .init(get: { i < w.wrappedValue.urls.count ? w.wrappedValue.urls[i] : "" }, set: { if i < w.wrappedValue.urls.count { w.wrappedValue.urls[i] = $0 } }))
                        .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("url-\(i)")
                    if !w.wrappedValue.urls[i].isEmpty, WebAction.normalize(w.wrappedValue.urls[i]) == nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                }
            }
            .onDelete { w.wrappedValue.urls.remove(atOffsets: $0) }
            Button("Thêm website", systemImage: "plus") { w.wrappedValue.urls.append("") }
        } header: { Text("Địa chỉ") } footer: { Text("Mở bằng trình duyệt mặc định của Mac.") }
    }

    private func system(_ s: SystemCommand) -> some View {
        Section {
            ForEach(SystemCommand.allCases, id: \.self) { c in
                Button { step.action = .system(c) } label: {
                    HStack { Label(c.label, systemImage: c.icon); Spacer(); if c == s { Image(systemName: "checkmark").foregroundStyle(Theme.accent) } }
                }.foregroundStyle(.primary)
            }
        }
    }

    private func menu(_ m: MenuAction) -> some View {
        Section {
            TextField("File > Export > Export As", text: .init(get: { m.path.joined(separator: " > ") }, set: { step.action = .menu(MenuAction($0.components(separatedBy: ">").map { $0.trimmingCharacters(in: .whitespaces) })) }))
                .autocorrectionDisabled().accessibilityIdentifier("menu-path")
        } header: { Text("Đường dẫn menu") } footer: { Text("Gõ đúng tên menu như trên Mac, ngăn cách bằng dấu >. Hữu ích khi phím tắt khác nhau giữa các phiên bản phần mềm.") }
    }

    private func script(_ s: Binding<ScriptAction>, _ example: String) -> some View {
        Section {
            TextEditor(text: s.source).font(.system(.callout, design: .monospaced)).frame(minHeight: 140).autocorrectionDisabled().textInputAutocapitalization(.never)
        } header: { Text("Nội dung") } footer: { Text("Ví dụ: \(example)\n\nScript chỉ chạy khi bạn đã bật “Cho phép chạy Shell và AppleScript” trong NN Deck trên Mac, và duyệt nội dung này tại Mac.") }
    }

    private func shortcut(_ s: ShortcutAction) -> some View {
        Section {
            TextField("Tên Shortcut", text: .init(get: { s.name }, set: { step.action = .shortcut(ShortcutAction($0)) }))
            ForEach(client.shortcuts, id: \.self) { n in
                Button { step.action = .shortcut(ShortcutAction(n)) } label: { HStack { Text(n); Spacer(); if n == s.name { Image(systemName: "checkmark").foregroundStyle(Theme.accent) } } }.foregroundStyle(.primary)
            }
        } header: { Text("Shortcut trên Mac") }.onAppear { client.requestShortcuts() }
    }

    private func midi(_ m: Binding<MIDIAction>) -> some View {
        Section {
            Picker("Loại", selection: m.kind) { ForEach(MIDIAction.Kind.allCases, id: \.self) { Text($0.label).tag($0) } }
            Stepper("Kênh: \(m.wrappedValue.channel)", value: m.channel, in: 1...16)
            Stepper("Số: \(m.wrappedValue.number)", value: m.number, in: 0...127)
            if m.wrappedValue.kind != .programChange { Stepper("Giá trị: \(m.wrappedValue.value)", value: m.value, in: 0...127) }
        } footer: { Text("Trong phần mềm nhận MIDI, chọn thiết bị “NN Deck”.") }
    }

    @ViewBuilder private func http(_ h: Binding<HTTPAction>) -> some View {
        Section("Yêu cầu") {
            Picker("Phương thức", selection: h.method) { ForEach(["GET", "POST", "PUT", "PATCH", "DELETE"], id: \.self) { Text($0) } }
            TextField("https://", text: h.url).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
        }
        Section {
            TextEditor(text: .init(get: { h.wrappedValue.headers.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n") },
                                   set: { v in h.wrappedValue.headers = Dictionary(v.split(separator: "\n").compactMap { l in
                                       let p = l.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                                       return p.count == 2 ? (p[0], p[1]) : nil }, uniquingKeysWith: { _, b in b }) })).frame(minHeight: 60).autocorrectionDisabled().textInputAutocapitalization(.never)
        } header: { Text("Header (mỗi dòng: Tên: giá trị)") } footer: { Text("Header được lưu dạng chữ thường trong cấu hình và tệp xuất. Tránh đặt mật khẩu ở đây.") }
        if h.wrappedValue.method != "GET" { Section("Nội dung") { TextEditor(text: h.body).frame(minHeight: 90).autocorrectionDisabled().textInputAutocapitalization(.never) } }
    }

    @ViewBuilder private func navigation(_ n: Navigation) -> some View {
        if case .openFolder(let id) = n {
            Section {
                TextField("Tên thư mục", text: .init(get: { client.config.profile(profileID)?.folders.first { $0.id == id }?.name ?? "" },
                                                    set: { v in client.edit(profileID) { p in if let i = p.folders.firstIndex(where: { $0.id == id }) { p.folders[i].name = v } } })).accessibilityIdentifier("folder-name")
            } header: { Text("Thư mục") } footer: { Text("Đóng cửa sổ này rồi bấm vào nút để mở thư mục và thêm nút con.") }
        } else {
            Section {
                option("Trang sau", n == .nextPage) { .nextPage }
                option("Trang trước", n == .previousPage) { .previousPage }
                option("Quay lại (thư mục)", n == .back) { .back }
                ForEach(client.config.profile(profileID)?.pages.indices ?? 0..<0, id: \.self) { i in option("Tới trang \(i + 1)", n == .page(i)) { .page(i) } }
            }
            Section("Chuyển profile") { ForEach(client.config.profiles) { p in option(p.name, n == .profile(p.id)) { .profile(p.id) } } }
        }
    }
    private func option(_ t: String, _ on: Bool, _ v: @escaping () -> Navigation) -> some View {
        Button { step.action = .navigate(v()) } label: { HStack { Text(t); Spacer(); if on { Image(systemName: "checkmark").foregroundStyle(Theme.accent) } } }.foregroundStyle(.primary)
    }
}

/// Nhập mili giây, có nút tăng giảm 100 ms.
struct DelayField: View {
    @Binding var ms: Int
    var body: some View {
        HStack {
            TextField("0", value: .init(get: { ms }, set: { ms = $0.clamped(to: 0...ActionStep.maxDelayMs) }), format: .number.grouping(.never)).keyboardType(.numberPad).accessibilityIdentifier("delay")
            Text("ms").foregroundStyle(.secondary)
            Stepper("", value: $ms, in: 0...ActionStep.maxDelayMs, step: 100).labelsHidden()
        }
    }
}
