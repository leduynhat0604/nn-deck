import NNDeckKit
import SwiftUI

enum Symbols {
    static let groups: [(String, [String])] = [
        ("Ảnh & màu", ["camera.fill", "camera.aperture", "camera.filters", "photo.fill", "photo.stack.fill", "slider.horizontal.3", "paintbrush.fill", "paintbrush.pointed.fill",
                       "paintpalette.fill", "eyedropper", "eyedropper.halffull", "crop", "crop.rotate", "wand.and.stars", "circle.lefthalf.filled", "circle.righthalf.filled", "sun.max.fill",
                       "moon.fill", "drop.fill", "sparkles", "bandage.fill", "highlighter", "pencil.tip", "lasso", "square.3.layers.3d", "square.stack.3d.up.fill", "circle.dashed", "rectangle.split.2x1.fill", "flag.fill", "flag.slash.fill", "star.fill", "star.slash", "eye.fill", "eye.slash.fill"]),
        ("Video & âm thanh", ["film.fill", "film.stack.fill", "video.fill", "scissors", "timeline.selection", "waveform", "waveform.path.ecg", "playpause.fill", "play.fill", "pause.fill", "stop.fill", "record.circle",
                              "backward.fill", "forward.fill", "backward.end.fill", "forward.end.fill", "speaker.wave.3.fill", "speaker.wave.1.fill", "speaker.slash.fill", "mic.fill", "mic.slash.fill", "music.note", "headphones", "pianokeys", "bookmark.fill"]),
        ("Hệ thống", ["macstudio.fill", "desktopcomputer", "macwindow", "display", "keyboard.fill", "command", "option", "gearshape.fill", "power", "lock.fill", "lock.open.fill", "folder.fill", "doc.fill", "doc.on.doc.fill",
                      "doc.on.clipboard.fill", "trash.fill", "externaldrive.fill", "wifi", "bolt.fill", "terminal.fill", "app.fill", "square.grid.3x3.fill", "camera.viewfinder", "magnifyingglass", "plus.magnifyingglass", "minus.magnifyingglass", "square.and.arrow.down.fill", "square.and.arrow.up.fill"]),
        ("Mũi tên & dấu", ["arrow.uturn.backward", "arrow.uturn.forward", "arrow.clockwise", "arrow.counterclockwise", "arrow.left", "arrow.right", "arrow.up", "arrow.down", "chevron.left", "chevron.right", "arrow.left.arrow.right",
                           "arrow.up.left.and.arrow.down.right", "plus", "minus", "xmark", "checkmark", "plus.circle.fill", "checkmark.circle.fill", "xmark.circle.fill", "exclamationmark.triangle.fill", "repeat"]),
        ("Công việc", ["briefcase.fill", "calendar", "clock.fill", "envelope.fill", "paperplane.fill", "message.fill", "text.bubble.fill", "phone.fill", "person.fill", "person.2.fill", "globe", "safari.fill", "link", "cart.fill",
                       "creditcard.fill", "chart.bar.fill", "note.text", "list.bullet", "text.cursor", "character.cursor.ibeam", "book.fill", "house.fill", "building.2.fill", "airplane", "car.fill", "cup.and.saucer.fill", "heart.fill", "gamecontroller.fill", "lightbulb.fill", "flame.fill", "leaf.fill"]),
    ]
}

struct SymbolPicker: View {
    let pick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    // Gõ đúng tên SF Symbol thì dùng được cả biểu tượng ngoài danh sách.
                    let q = search.trimmingCharacters(in: .whitespaces).lowercased()
                    if !q.isEmpty, UIImage(systemName: q) != nil { grid([q]) }
                    ForEach(Symbols.groups, id: \.0) { g in
                        let list = q.isEmpty ? g.1 : g.1.filter { $0.contains(q) }
                        if !list.isEmpty { Text(g.0).font(.headline); grid(list) }
                    }
                }.padding()
            }
            .searchable(text: $search, prompt: "Tên biểu tượng (tiếng Anh)")
            .navigationTitle("Biểu tượng").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } } }
        }
    }
    private func grid(_ l: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 10)], spacing: 10) {
            ForEach(l, id: \.self) { s in
                Button { pick(s); dismiss() } label: {
                    Image(systemName: s).font(.system(size: 21)).foregroundStyle(.white).frame(width: 52, height: 52).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }.accessibilityLabel(s)
            }
        }
    }
}

struct AppIconView: View {
    let path: String
    var size: CGFloat = 34
    @Environment(DeckClient.self) private var client
    var body: some View {
        Group {
            if let d = client.appIcons[path], let i = UIImage(data: d) { Image(uiImage: i).resizable().scaledToFit() } else { Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.secondary).padding(4) }
        }.frame(width: size, height: size).onAppear { client.requestIcon(path) }
    }
}

struct AppPicker: View {
    let pick: (AppInfo) -> Void
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    private var list: [AppInfo] {
        let l = client.apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        return l.filter(\.running) + l.filter { !$0.running }
    }
    var body: some View {
        NavigationStack {
            List(list) { a in
                Button { pick(a); dismiss() } label: {
                    HStack(spacing: 12) {
                        AppIconView(path: a.path)
                        VStack(alignment: .leading) { Text(a.name).foregroundStyle(.white); if a.running { Text("Đang mở").font(.caption).foregroundStyle(.green) } }
                    }
                }.accessibilityIdentifier("app-\(a.name)")
            }
            .overlay {
                if client.apps.isEmpty {
                    if client.isOnline { ProgressView("Đang lấy danh sách từ Mac…") } else { ContentUnavailableView("Cần kết nối Mac", systemImage: "wifi.slash", description: Text("Danh sách ứng dụng được lấy từ Mac.")) }
                }
            }
            .searchable(text: $search, prompt: "Tìm ứng dụng")
            .navigationTitle("Ứng dụng trên Mac").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } } }
            .onAppear { client.requestApps() }
        }
    }
}

struct HotkeyEditor: View {
    @Binding var hotkey: Hotkey
    @Environment(DeckClient.self) private var client

    private static let presets: [(String, Hotkey)] = [
        ("Copy", Hotkey("c", .command)), ("Paste", Hotkey("v", .command)), ("Undo", Hotkey("z", .command)), ("Redo", Hotkey("z", [.command, .shift])),
        ("Save", Hotkey("s", .command)), ("Inspector", Hotkey("i", [.command, .option])),
    ]

    var body: some View {
        Section {
            Text(hotkey.key.isEmpty ? "Chưa đặt phím" : hotkey.display).font(.system(size: 34, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity).padding(.vertical, 8).accessibilityIdentifier("hotkey-display")
            HStack(spacing: 8) { mod("⌃", "Control", .control); mod("⌥", "Option", .option); mod("⇧", "Shift", .shift); mod("⌘", "Command", .command); mod("fn", "Fn", .fn) }
            NavigationLink { KeyPicker(key: $hotkey.key) } label: { LabeledContent("Phím", value: KeyTable.display(hotkey.key)) }.accessibilityIdentifier("pick-key")
            Button {
                client.recording ? client.stopRecording() : client.recordHotkey { h in if let h { hotkey.key = h.key; hotkey.modifiers = h.modifiers } }
            } label: {
                Label(client.recording ? "Đang chờ bạn bấm phím trên Mac… (chạm để huỷ)" : "Ghi từ bàn phím Mac", systemImage: client.recording ? "record.circle.fill" : "record.circle")
            }.disabled(!client.isOnline).accessibilityIdentifier("record")
        } header: { Text("Tổ hợp phím") }
        Section {
            Toggle("Giữ phím khi giữ nút", isOn: $hotkey.hold)
        } footer: { Text("Ví dụ giữ Space để kéo ảnh trong Photoshop. Chỉ có tác dụng khi nút có đúng một action.") }
        Section("Chọn nhanh") {
            ForEach(Self.presets, id: \.0) { n, h in
                Button { hotkey.key = h.key; hotkey.modifiers = h.modifiers } label: { LabeledContent(n, value: h.display) }.foregroundStyle(.primary)
            }
        }
    }

    private func mod(_ s: String, _ name: String, _ m: Modifiers) -> some View {
        let on = hotkey.modifiers.contains(m)
        return Button { if on { hotkey.modifiers.remove(m) } else { hotkey.modifiers.insert(m) } } label: {
            Text(s).font(.title3.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                .background(on ? Theme.accent : Theme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).foregroundStyle(.white)
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("mod-\(name)")
    }
}

private struct KeyPicker: View {
    @Binding var key: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(KeyTable.sections, id: \.title) { s in
                    Text(s.title).font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: s.keys[0].display.count > 2 ? 84 : 48), spacing: 8)], spacing: 8) {
                        ForEach(s.keys, id: \.name) { k in
                            Button { key = k.name; dismiss() } label: {
                                Text(k.display).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 46)
                                    .background(k.name == key ? Theme.accent : Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous)).foregroundStyle(.white)
                            }.accessibilityIdentifier("pick-\(k.name)")
                        }
                    }
                }
            }.padding()
        }.navigationTitle("Chọn phím")
    }
}
