import NNDeckKit
import SwiftUI

/// Phím tắt thật của ứng dụng đang ở phía trước trên Mac, đọc từ thanh menu của chính nó. Chạm để chạy, giữ để ghim lên Deck.
struct AppShortcutsView: View {
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var counts: [String: Int] = [:]
    @State private var pressed: String?

    var body: some View {
        NavigationStack {
            Group {
                if !client.isOnline { ContentUnavailableView("Chưa kết nối Mac", systemImage: "wifi.slash") }
                else if let m = client.menu {
                    if let p = m.problem { ContentUnavailableView("Chưa đọc được menu", systemImage: "lock", description: Text(p)) }
                    else if m.items.isEmpty { ContentUnavailableView("\(m.name) không có phím tắt trong menu", systemImage: "command") }
                    else { list(m) }
                } else if client.menuLoaded { ContentUnavailableView("Không có ứng dụng nào ở phía trước", systemImage: "macwindow") }
                else { ProgressView("Đang đọc menu trên Mac…") }
            }
            .navigationTitle(client.menu?.name ?? "Phím tắt").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .onAppear { client.requestMenu() }
        .onChange(of: client.macStatus.frontApp) { client.requestMenu() }
        .onChange(of: client.menu?.bundleID, initial: true) { _, id in counts = id.flatMap { UserDefaults.standard.dictionary(forKey: "menu-\($0)") as? [String: Int] } ?? [:] }
    }

    private func list(_ m: AppMenu) -> some View {
        let hit = query.isEmpty ? m.items : m.items.filter { $0.path.joined(separator: " ").localizedStandardContains(query) }
        let often = m.items.filter { counts[$0.id] != nil }.sorted { counts[$0.id]! > counts[$1.id]! }.prefix(6)
        let groups = Dictionary(grouping: hit) { $0.path[0] }
        var order: [String] = []
        for i in hit where !order.contains(i.path[0]) { order.append(i.path[0]) }
        return List {
            if query.isEmpty, !often.isEmpty { Section("Hay bấm") { ForEach(Array(often)) { row($0, m) } } }
            ForEach(order, id: \.self) { g in Section(g) { ForEach(groups[g]!) { row($0, m) } } }
            Section {} footer: { Text("Danh sách đọc trực tiếp từ menu của \(m.name) nên luôn đúng với bản đang cài. Giữ một dòng để ghim lên Deck.") }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Tìm lệnh")
        .accessibilityIdentifier("menu-list")
    }

    private func row(_ i: MenuItem, _ m: AppMenu) -> some View {
        Button {
            Haptics.press(); pressed = i.id
            client.pressMenu(i, in: m.bundleID)
            counts[i.id, default: 0] += 1
            UserDefaults.standard.set(counts, forKey: "menu-\(m.bundleID)")
            Task { try? await Task.sleep(for: .milliseconds(300)); pressed = nil }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.title).foregroundStyle(i.enabled ? .white : .white.opacity(0.4))
                    if i.path.count > 2 { Text(i.path[1..<(i.path.count - 1)].joined(separator: " › ")).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(i.hotkey.display).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(Theme.accent)
            }.contentShape(Rectangle())
        }
        .listRowBackground(pressed == i.id ? Theme.accent.opacity(0.3) : nil)
        .contextMenu { Button("Ghim lên Deck", systemImage: "pin") { pin(i, m) } }
    }

    /// Ghim vào profile gắn với ứng dụng này; chưa có thì tạo.
    private func pin(_ i: MenuItem, _ m: AppMenu) {
        let b = DeckButton(title: i.title, icon: .symbol("command"), color: "#1F4E8C", actions: [ActionStep(.hotkey(i.hotkey))])
        let linked = client.config.profiles.first { p in p.linkedApp.map { m.bundleID == $0 || m.bundleID.hasPrefix($0 + ".") } ?? false }
        var p = linked ?? Profile(name: m.name.uppercased(), symbol: "app.fill", accent: "#4C8DFF", pages: [Page(name: "Ghim")], linkedApp: m.bundleID)
        let size = p.columns * p.rows
        for n in p.pages.indices {
            let used = Set(p.pages[n].buttons.map(\.slot))
            if let free = (0..<size).first(where: { !used.contains($0) }) {
                var b = b; b.slot = free
                p.pages[n].buttons.append(b)
                return done(p)
            }
        }
        p.pages.append(Page(name: "Ghim", buttons: [b]))
        done(p)
    }
    private func done(_ p: Profile) { client.update(p); client.toast = "Đã ghim vào profile \(p.name)." }
}
