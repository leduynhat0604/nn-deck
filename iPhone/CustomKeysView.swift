import NNDeckKit
import SwiftUI

/// Mọi phím của một profile dưới dạng danh sách: thấy ngay phím làm gì, chạm để đổi chức năng hoặc ảnh.
struct CustomKeysView: View {
    @Environment(DeckClient.self) private var client
    @State private var chosen: UUID?
    @State private var target: EditTarget?
    @State private var made: UUID? // phím vừa tạo, để cuộn tới nó khi đóng bảng sửa
    private var profile: Profile? { client.config.profile(chosen ?? client.view.profileID) ?? client.config.profiles.first }

    var body: some View {
        ScrollViewReader { proxy in
        List {
            if let p = profile {
                Section {
                    Picker("Profile", selection: .init(get: { p.id }, set: { chosen = $0 })) { ForEach(client.config.profiles) { Label($0.name, systemImage: $0.symbol).tag($0.id) } }.accessibilityIdentifier("keys-profile")
                    Button("Tạo phím mới", systemImage: "plus.circle.fill") { create(p) }.accessibilityIdentifier("new-key")
                } footer: { Text("Mỗi phím có chức năng và hình đại diện riêng. Phím mới nằm ở ô trống đầu tiên của profile này.") }
                ForEach(Array(p.pages.enumerated()), id: \.element.id) { i, page in rows(p, page, p.pages.count > 1 || !page.name.isEmpty ? "Trang \(i + 1)\(page.name.isEmpty ? "" : " · \(page.name)")" : "Các phím") }
                ForEach(p.folders) { f in ForEach(f.pages) { rows(p, $0, "Thư mục \(f.name)") } }
            }
        }
        .navigationTitle("Phím tuỳ chỉnh").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $target, onDismiss: { if let id = made { made = nil; withAnimation { proxy.scrollTo(id, anchor: .center) } } }) { ButtonEditorView(target: $0) }
        }
    }

    @ViewBuilder private func rows(_ p: Profile, _ page: Page, _ title: String) -> some View {
        if !page.buttons.isEmpty {
            Section(title) {
                ForEach(page.buttons.sorted { $0.slot < $1.slot }) { b in
                    Button { target = EditTarget(profileID: p.id, buttonID: b.id) } label: {
                        HStack(spacing: 14) {
                            KeyFace(button: b, size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.title.isEmpty ? "Không tên" : b.title).foregroundStyle(.white)
                                Text(b.does(p, client.config)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("customkey-\(b.title)").id(b.id)
                }
            }
        }
    }

    private func create(_ p: Profile) {
        let b = DeckButton.blank()
        client.edit(p.id) { q in
            if let page = q.pages.first(where: { $0.firstFreeSlot(capacity: q.capacity) != nil }) {
                var b = b; b.slot = page.firstFreeSlot(capacity: q.capacity) ?? 0
                q.addButton(b, pageID: page.id)
            } else {
                let page = Page(); q.pages.append(page); q.addButton(b, pageID: page.id)
            }
        }
        made = b.id
        target = EditTarget(profileID: p.id, buttonID: b.id, isNew: true)
    }
}

extension DeckButton {
    static let blankTitle = "Nút mới"
    static func blank(_ slot: Int = 0) -> DeckButton { DeckButton(slot: slot, title: blankTitle, icon: .symbol("app.dashed")) }
    var isBlank: Bool { actions.isEmpty && longPress.isEmpty && title == Self.blankTitle && icon == .symbol("app.dashed") }
    /// Một dòng nói phím này làm gì.
    func does(_ p: Profile?, _ c: DeckConfig) -> String {
        if actions.isEmpty { return "Chưa gán chức năng" }
        let first = "\(actions[0].action.title): \(actions[0].action.summary(p, c))"
        return actions.count > 1 ? "\(first) và \(actions.count - 1) bước nữa" : first
    }
}
