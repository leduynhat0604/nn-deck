import NNDeckKit
import SwiftUI

/// Nút yêu thích từ mọi profile. Danh sách lưu trên iPhone này, theo mã nút.
@MainActor @Observable
final class Favorites {
    static let shared = Favorites()
    private(set) var ids: [String] = UserDefaults.standard.stringArray(forKey: "favorites") ?? []
    func contains(_ id: UUID) -> Bool { ids.contains(id.uuidString) }
    func toggle(_ id: UUID) {
        if let i = ids.firstIndex(of: id.uuidString) { ids.remove(at: i) } else { ids.append(id.uuidString) }
        UserDefaults.standard.set(ids, forKey: "favorites")
    }
    func items(in profiles: [Profile]) -> [(profile: Profile, button: DeckButton)] {
        ids.compactMap(UUID.init(uuidString:)).compactMap { id in
            for p in profiles { if let b = p.button(id) { return (p, b) } }
            return nil
        }
    }
}

struct FavoritesView: View {
    let run: (DeckButton, Bool, UUID) -> Void
    @Environment(DeckClient.self) private var client

    var body: some View {
        let items = Favorites.shared.items(in: client.config.profiles)
        if items.isEmpty {
            ContentUnavailableView("Chưa có nút yêu thích", systemImage: "star", description: Text("Bấm bút chì ở màn hình Deck, giữ một nút rồi chọn “Thêm vào yêu thích”."))
        } else {
            GeometryReader { g in
                let wide = g.size.width > g.size.height, cols = wide ? 5 : 3, gap: CGFloat = 12
                let w = floor((g.size.width - 40 - gap * CGFloat(cols - 1)) / CGFloat(cols))
                let f = CGSize(width: w, height: w)
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(w), spacing: gap), count: cols), spacing: gap) {
                        ForEach(items, id: \.button.id) { p, b in
                            LiveKey(button: b, frame: f, owner: p.id) { run(b, $0, p.id) }
                                .contextMenu { Button("Bỏ khỏi yêu thích", systemImage: "star.slash") { Favorites.shared.toggle(b.id) } }
                        }
                    }.padding(20)
                }
            }
        }
    }
}
