import Foundation

// Mọi kiểu dữ liệu ở đây tự giải mã với giá trị mặc định cho trường bị thiếu,
// nhờ vậy cấu hình cũ vẫn đọc được sau khi cập nhật ứng dụng.

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback()
    }
}

public struct DeckConfig: Codable, Equatable, Sendable {
    public var schema: Int
    public var revision: Int
    public var profiles: [Profile]

    public init(schema: Int = 1, revision: Int = 0, profiles: [Profile] = []) {
        self.schema = schema
        self.revision = revision
        self.profiles = profiles
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.value(.schema, 1)
        revision = try c.value(.revision, 0)
        profiles = try c.value(.profiles, [])
    }

    public func profile(_ id: UUID?) -> Profile? { profiles.first { $0.id == id } }

    public var assetIDs: Set<String> { profiles.reduce(into: []) { $0.formUnion($1.assetIDs) } }
}

public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var symbol: String
    public var accent: String
    public var background: Background
    /// Kích thước lưới ở chiều dọc. Khi xoay ngang, hàng và cột hoán đổi.
    public var rows: Int
    public var columns: Int
    public var pages: [Page]
    public var folders: [Folder]
    /// Bundle ID của ứng dụng gắn với profile (tự chuyển profile, đưa app lên trước khi gửi phím).
    public var linkedApp: String?
    /// Đưa `linkedApp` lên trước rồi mới gửi phím, tránh gõ nhầm sang ứng dụng khác.
    public var focusLinkedApp: Bool
    /// Do Mac cấp, tăng sau mỗi lần lưu. Dùng để phát hiện xung đột khi sửa ngoại tuyến.
    public var version: Int

    public static let rowRange = 1...8
    public static let columnRange = 1...6

    public init(id: UUID = UUID(), name: String, symbol: String = "square.grid.3x3.fill", accent: String = "#4C8DFF",
                background: Background = .init(), rows: Int = 5, columns: Int = 3, pages: [Page] = [Page()],
                folders: [Folder] = [], linkedApp: String? = nil, focusLinkedApp: Bool = true, version: Int = 0) {
        self.id = id; self.name = name; self.symbol = symbol; self.accent = accent
        self.background = background; self.rows = rows; self.columns = columns
        self.pages = pages; self.folders = folders; self.linkedApp = linkedApp
        self.focusLinkedApp = focusLinkedApp; self.version = version
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.value(.id, UUID())
        name = try c.value(.name, "Profile")
        symbol = try c.value(.symbol, "square.grid.3x3.fill")
        accent = try c.value(.accent, "#4C8DFF")
        background = try c.value(.background, Background())
        rows = try c.value(.rows, 5).clamped(to: Self.rowRange)
        columns = try c.value(.columns, 3).clamped(to: Self.columnRange)
        pages = try c.value(.pages, [])
        if pages.isEmpty { pages = [Page()] }
        folders = try c.value(.folders, [])
        linkedApp = try c.decodeIfPresent(String.self, forKey: .linkedApp)
        focusLinkedApp = try c.value(.focusLinkedApp, true)
        version = try c.value(.version, 0)
    }
}

public struct Background: Codable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable { case plain, glow, image }
    public var style: Style
    public var color: String
    public var asset: String?

    public init(style: Style = .glow, color: String = "#101216", asset: String? = nil) {
        self.style = style; self.color = color; self.asset = asset
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        style = (try? c.decode(Style.self, forKey: .style)) ?? .glow
        color = try c.value(.color, "#101216")
        asset = try c.decodeIfPresent(String.self, forKey: .asset)
    }
}

public struct Page: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var buttons: [DeckButton]

    public init(id: UUID = UUID(), name: String = "", buttons: [DeckButton] = []) {
        self.id = id; self.name = name; self.buttons = buttons
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.value(.id, UUID())
        name = try c.value(.name, "")
        buttons = try c.value(.buttons, [])
    }

    public func button(at slot: Int) -> DeckButton? { buttons.first { $0.slot == slot } }
    public func firstFreeSlot(capacity: Int) -> Int? {
        let used = Set(buttons.map(\.slot))
        return (0..<capacity).first { !used.contains($0) }
    }
}

public struct Folder: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var pages: [Page]

    public init(id: UUID = UUID(), name: String, pages: [Page] = [Page()]) {
        self.id = id; self.name = name; self.pages = pages
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.value(.id, UUID())
        name = try c.value(.name, "Thư mục")
        pages = try c.value(.pages, [])
        if pages.isEmpty { pages = [Page()] }
    }
}

public enum ButtonIcon: Codable, Equatable, Sendable {
    case symbol(String)
    case emoji(String)
    case image(String)
    case none

    private enum K: String, CodingKey { case kind, value }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let v = try c.value(.value, "")
        switch try c.value(.kind, "none") {
        case "symbol": self = .symbol(v)
        case "emoji": self = .emoji(v)
        case "image": self = .image(v)
        default: self = .none
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case .symbol(let v): try c.encode("symbol", forKey: .kind); try c.encode(v, forKey: .value)
        case .emoji(let v): try c.encode("emoji", forKey: .kind); try c.encode(v, forKey: .value)
        case .image(let v): try c.encode("image", forKey: .kind); try c.encode(v, forKey: .value)
        case .none: try c.encode("none", forKey: .kind)
        }
    }
}

public struct DeckButton: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Vị trí theo thứ tự đọc (trái sang phải, trên xuống dưới) nên giữ nguyên thứ tự khi xoay máy.
    public var slot: Int
    public var title: String
    public var showTitle: Bool
    public var icon: ButtonIcon
    public var color: String
    public var actions: [ActionStep]
    /// Chạy khi giữ nút. Rỗng nghĩa là nút không phân biệt chạm và giữ.
    public var longPress: [ActionStep]
    public var stopOnError: Bool
    public var confirm: Bool

    public init(id: UUID = UUID(), slot: Int = 0, title: String = "", showTitle: Bool = true,
                icon: ButtonIcon = .symbol("app.dashed"), color: String = "#24272E", actions: [ActionStep] = [],
                longPress: [ActionStep] = [], stopOnError: Bool = true, confirm: Bool = false) {
        self.id = id; self.slot = slot; self.title = title; self.showTitle = showTitle
        self.icon = icon; self.color = color; self.actions = actions; self.longPress = longPress
        self.stopOnError = stopOnError; self.confirm = confirm
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.value(.id, UUID())
        slot = max(0, try c.value(.slot, 0))
        title = try c.value(.title, "")
        showTitle = try c.value(.showTitle, true)
        icon = try c.value(.icon, .none)
        color = try c.value(.color, "#24272E")
        actions = try c.value(.actions, [])
        longPress = try c.value(.longPress, [])
        stopOnError = try c.value(.stopOnError, true)
        confirm = try c.value(.confirm, false)
    }

    public var activeActions: [ActionStep] { actions.filter(\.enabled) }
    public var activeLongPress: [ActionStep] { longPress.filter(\.enabled) }

    /// Phím tắt duy nhất ở chế độ giữ: phím được nhấn xuống khi chạm và nhả ra khi nhấc tay.
    public var holdHotkey: Hotkey? {
        let active = activeActions
        guard active.count == 1, case .hotkey(let h) = active[0].action, h.hold else { return nil }
        return h
    }

    public var folderID: UUID? {
        for step in activeActions { if case .navigate(.openFolder(let id)) = step.action { return id } }
        return nil
    }

    /// Luôn hỏi lại trước khi chạy, kể cả khi người dùng không bật tuỳ chọn xác nhận.
    public func needsConfirmation(longPress long: Bool) -> Bool {
        confirm || (long ? activeLongPress : activeActions).contains { $0.action.isDestructive }
    }
}

// MARK: - Thao tác trên profile

extension Comparable {
    public func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}

/// Nơi chứa một nhóm trang: gốc của profile hoặc một thư mục.
public enum PageContainer: Equatable, Hashable, Codable, Sendable {
    case root
    case folder(UUID)
}

extension Profile {
    public var capacity: Int { rows * columns }

    public var allPages: [Page] { pages + folders.flatMap(\.pages) }
    public var allButtons: [DeckButton] { allPages.flatMap(\.buttons) }

    public var assetIDs: Set<String> {
        var ids = Set(allButtons.compactMap { b -> String? in
            if case .image(let id) = b.icon { return id } else { return nil }
        })
        if let a = background.asset { ids.insert(a) }
        return ids
    }

    public func pages(in container: PageContainer) -> [Page] {
        switch container {
        case .root: return pages
        case .folder(let id): return folders.first { $0.id == id }?.pages ?? []
        }
    }

    public mutating func setPages(_ new: [Page], in container: PageContainer) {
        let value = new.isEmpty ? [Page()] : new
        switch container {
        case .root: pages = value
        case .folder(let id):
            if let i = folders.firstIndex(where: { $0.id == id }) { folders[i].pages = value }
        }
    }

    public func button(_ id: UUID) -> DeckButton? { allButtons.first { $0.id == id } }

    private mutating func mutatePages(_ body: (inout Page) -> Void) {
        for i in pages.indices { body(&pages[i]) }
        for f in folders.indices { for i in folders[f].pages.indices { body(&folders[f].pages[i]) } }
    }

    public mutating func updateButton(_ button: DeckButton) {
        mutatePages { page in
            if let i = page.buttons.firstIndex(where: { $0.id == button.id }) { page.buttons[i] = button }
        }
    }

    public mutating func addButton(_ button: DeckButton, pageID: UUID) {
        mutatePages { page in
            guard page.id == pageID else { return }
            page.buttons.removeAll { $0.slot == button.slot }
            page.buttons.append(button)
        }
    }

    public mutating func deleteButton(_ id: UUID) {
        mutatePages { $0.buttons.removeAll { $0.id == id } }
        pruneFolders()
    }

    /// Di chuyển nút tới một ô; nếu ô đã có nút thì hai nút đổi chỗ cho nhau.
    public mutating func moveButton(_ id: UUID, toPage pageID: UUID, slot: Int) {
        guard var moving = button(id), let from = allPages.first(where: { $0.buttons.contains { $0.id == id } }),
              let target = allPages.first(where: { $0.id == pageID }) else { return }
        let occupant = target.button(at: slot)
        if occupant?.id == id { return }
        let oldSlot = moving.slot
        mutatePages { $0.buttons.removeAll { $0.id == id || $0.id == occupant?.id } }
        moving.slot = slot
        mutatePages { page in
            if page.id == pageID { page.buttons.append(moving) }
            if page.id == from.id, var o = occupant { o.slot = oldSlot; page.buttons.append(o) }
        }
    }

    /// Nhân bản nút vào ô trống gần nhất, tạo trang mới nếu trang hiện tại đã đầy.
    @discardableResult
    public mutating func duplicateButton(_ id: UUID, in container: PageContainer) -> UUID? {
        guard var copy = button(id) else { return nil }
        var list = pages(in: container)
        guard let p = list.firstIndex(where: { $0.buttons.contains { $0.id == id } }) else { return nil }
        copy.id = UUID()
        copy.actions = copy.actions.map { $0.withNewID() }
        copy.longPress = copy.longPress.map { $0.withNewID() }
        if let folderID = copy.folderID, let folder = folders.first(where: { $0.id == folderID }) {
            // Mỗi nút thư mục có nội dung riêng, nếu không xoá một nút sẽ ảnh hưởng nút kia.
            let (clone, map) = folder.cloned()
            folders.append(clone)
            copy.actions = copy.actions.map { $0.remapped(map) }
        }
        if let free = list[p].firstFreeSlot(capacity: capacity) {
            copy.slot = free
            list[p].buttons.append(copy)
        } else {
            copy.slot = 0
            list.insert(Page(buttons: [copy]), at: p + 1)
        }
        setPages(list, in: container)
        return copy.id
    }

    /// Đổi kích thước lưới. Nút không còn chỗ được dồn sang trang mới thay vì bị mất.
    public mutating func resizeGrid(rows newRows: Int, columns newColumns: Int) {
        rows = newRows.clamped(to: Self.rowRange)
        columns = newColumns.clamped(to: Self.columnRange)
        let cap = capacity
        func reflow(_ list: [Page]) -> [Page] {
            list.flatMap { page -> [Page] in
                var kept = page
                kept.buttons = page.buttons.filter { $0.slot < cap }
                var result = [kept]
                for var b in page.buttons.filter({ $0.slot >= cap }).sorted(by: { $0.slot < $1.slot }) {
                    if let i = result.firstIndex(where: { $0.firstFreeSlot(capacity: cap) != nil }) {
                        b.slot = result[i].firstFreeSlot(capacity: cap)!
                        result[i].buttons.append(b)
                    } else {
                        b.slot = 0
                        result.append(Page(name: page.name, buttons: [b]))
                    }
                }
                return result
            }
        }
        pages = reflow(pages)
        for i in folders.indices { folders[i].pages = reflow(folders[i].pages) }
    }

    /// Xoá các thư mục không còn nút nào mở tới.
    public mutating func pruneFolders() {
        while true {
            let used = Set(allButtons.flatMap { ($0.actions + $0.longPress).compactMap { step -> UUID? in
                if case .navigate(.openFolder(let id)) = step.action { return id } else { return nil }
            } })
            let kept = folders.filter { used.contains($0.id) }
            if kept.count == folders.count { return }
            folders = kept
        }
    }

    /// Bản sao độc lập với toàn bộ định danh mới.
    public func duplicated(name newName: String? = nil) -> Profile {
        var map: [UUID: UUID] = [id: UUID()]
        for page in allPages { map[page.id] = UUID() }
        for f in folders { map[f.id] = UUID() }
        var copy = self
        copy.id = map[id]!
        copy.version = 0
        if let newName { copy.name = newName }
        func remap(_ page: Page) -> Page {
            Page(id: map[page.id]!, name: page.name, buttons: page.buttons.map { $0.cloned(map) })
        }
        copy.pages = pages.map(remap)
        copy.folders = folders.map { Folder(id: map[$0.id]!, name: $0.name, pages: $0.pages.map(remap)) }
        return copy
    }
}

extension Folder {
    func cloned() -> (Folder, [UUID: UUID]) {
        let map = [id: UUID()]
        let copy = Folder(id: map[id]!, name: name, pages: pages.map { p in
            Page(name: p.name, buttons: p.buttons.map { $0.cloned(map) })
        })
        return (copy, map)
    }
}

extension DeckButton {
    func cloned(_ map: [UUID: UUID]) -> DeckButton {
        var b = self
        b.id = UUID()
        b.actions = actions.map { $0.withNewID().remapped(map) }
        b.longPress = longPress.map { $0.withNewID().remapped(map) }
        return b
    }
}

/// Vị trí người dùng đang xem, được khôi phục sau khi kết nối lại.
public struct ViewState: Codable, Equatable, Sendable {
    public var profileID: UUID?
    public var folderPath: [UUID]
    public var page: Int

    public init(profileID: UUID? = nil, folderPath: [UUID] = [], page: Int = 0) {
        self.profileID = profileID; self.folderPath = folderPath; self.page = page
    }

    public var container: PageContainer { folderPath.last.map { .folder($0) } ?? .root }

    /// Đưa vị trí về một nơi còn tồn tại trong cấu hình.
    public func validated(in config: DeckConfig) -> ViewState {
        guard let p = config.profile(profileID) ?? config.profiles.first else { return ViewState() }
        guard p.id == profileID else { return ViewState(profileID: p.id) }
        var path: [UUID] = []
        for f in folderPath { if p.folders.contains(where: { $0.id == f }) { path.append(f) } else { break } }
        var v = ViewState(profileID: p.id, folderPath: path, page: page)
        v.page = path == folderPath ? page.clamped(to: 0...max(0, p.pages(in: v.container).count - 1)) : 0
        return v
    }
}
