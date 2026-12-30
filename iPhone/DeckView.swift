import NNDeckKit
import SwiftUI

struct EditTarget: Identifiable, Equatable { let profileID: UUID, buttonID: UUID; var isNew = false; var id: UUID { buttonID } }

struct DeckView: View {
    @Environment(DeckClient.self) private var client
    @AppStorage("autoSwitch") private var autoSwitch = true
    @State private var editing = false
    @State private var target: EditTarget?
    @State private var sheet: SheetKind?
    @State private var confirming: (DeckButton, Bool, UUID?)?
    @State private var renaming: Page?
    @State private var newName = ""

    @State private var tab = Tab.deck
    @State private var talk: Conversation?
    @State private var shortcuts = false
    @State private var notchLeft = true
    @Environment(\.scenePhase) private var phase

    enum SheetKind: String, Identifiable { case profileSettings; var id: String { rawValue } }
    enum Tab: String, CaseIterable {
        case deck, assistant, running, profiles, favorites, settings
        var title: String { switch self { case .deck: "Deck"; case .assistant: "Trợ lý"; case .running: "Ứng dụng"; case .profiles: "Profile"; case .favorites: "Yêu thích"; case .settings: "Cài đặt" } }
        var icon: String { switch self { case .deck: "square.grid.2x2.fill"; case .assistant: "sparkles"; case .running: "macwindow.on.rectangle"; case .profiles: "square.stack.fill"; case .favorites: "star.fill"; case .settings: "gearshape.fill" } }
    }

    private var profile: Profile? { client.config.profile(client.view.profileID) ?? client.config.profiles.first }
    private var container: PageContainer { client.view.container }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            // Cùng một cây giao diện cho hai chiều, nên xoay máy không làm mất trạng thái của tab đang mở.
            let outer = wide ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 0))
            // Máy có Dynamic Island: thanh trên nằm hai bên đảo, nhường chiều cao cho phím to hơn.
            let island = !wide && geo.safeAreaInsets.top >= 59
            outer {
                if wide { leftRail.zIndex(1) }
                Group {
                    switch tab {
                    case .deck: deck(wide: wide, island: island).padding(.top, island ? 12 - geo.safeAreaInsets.top : 0)
                    case .assistant: if let talk { AssistantView(talk: talk) }
                    case .running: RunningAppsView()
                    case .profiles: ProfilesView { select($0); tab = .deck }
                    case .favorites: FavoritesView { b, long, owner in run(b, long: long, owner: owner) }
                    case .settings: SettingsView()
                    }
                }
                .scrollContentBackground(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if wide { if tab == .deck { rightRail.zIndex(1) } } else if !editing {
                    if tab == .deck || tab == .running { Notice(compact: false) }
                    tabBar
                }
            }
            // Chừa chỗ cho dải đèn và quầng sáng ở mép màn hình. Khi ngang, thanh home đã ẩn nên dùng luôn phần mép dưới.
            .padding(.leading, wide ? (notchLeft ? Self.beside(geo.safeAreaInsets.leading) : 20 - geo.safeAreaInsets.leading) : 6).padding(.trailing, wide ? (notchLeft ? 20 - geo.safeAreaInsets.trailing : Self.beside(geo.safeAreaInsets.trailing)) : 6).padding(.top, wide ? Self.edge : 0).padding(.bottom, wide ? Self.edge - geo.safeAreaInsets.bottom : 2)
            .background { if tab == .deck, let profile { ProfileBackground(profile: profile).animation(.easeInOut(duration: 0.25), value: profile.id) } else { Color.black.ignoresSafeArea() } }
        }
        .onAppear(perform: findNotch)
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in Task { try? await Task.sleep(for: .milliseconds(60)); findNotch() } }
        .ignoresSafeArea(.keyboard)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $shortcuts) { AppShortcutsView() }
        .sheet(item: $target, onDismiss: nil) { t in ButtonEditorView(target: t) }
        .sheet(item: $sheet) { s in
            switch s {
            case .profileSettings: if let profile { NavigationStack { ProfileSettingsView(id: profile.id, showsDone: true) } }
            }
        }
        .alert(confirming.map { "Chạy “\($0.0.title)”?" } ?? "", isPresented: .init(get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
            Button("Huỷ", role: .cancel) {}
            Button("Chạy", role: .destructive) { if let (b, long, owner) = confirming { client.press(b, gesture: long ? .long : .tap, confirmed: true, in: owner) } }
        } message: { Text("Thao tác này sẽ được thực hiện ngay trên Mac.") }
        .alert("Tên trang", isPresented: .init(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Tên trang", text: $newName)
            Button("Huỷ", role: .cancel) {}
            Button("Lưu") { if let r = renaming { editPages { if let i = $0.firstIndex(where: { $0.id == r.id }) { $0[i].name = newName } } } }
        }
        .staysAwake(talk?.isOn == true)
        .onChange(of: SiriRequest.shared.talk, initial: true) { siri() }
        .onChange(of: client.isOnline) { siri() }
        .onChange(of: tab) { _, t in if t != .assistant { talk?.stop() } }
        .onChange(of: phase) { _, p in if p == .background { talk?.stop() } }
        .onAppear {
            if talk == nil { talk = Conversation(client) }
            client.onNavigate = { navigate($0) }
            client.onRunFinished = { Haptics.result($0) }
            client.onFrontApp = { switchTo(app: $0) }
        }
        .onChange(of: client.isOnline, initial: true) { _, on in if on { addTabsProfileOnce(); client.requestApps() } }
        .onChange(of: client.apps.isEmpty, initial: true) { redesignOnce() }
    }

    @ViewBuilder private func deck(wide: Bool, island: Bool) -> some View {
        if let profile {
            VStack(spacing: 8) {
                if !wide {
                    Group { if island { islandBar(profile) } else { HStack(spacing: 8) { lead(profile); Spacer(minLength: 4); status(profile); controls(profile) } } }
                        .frame(height: 40).padding(.horizontal, 14)
                    strip(profile)
                }
                pager(profile, wide: wide)
                if !wide { pageBar(profile) }
            }
        } else { empty }
    }

    private var tabBar: some View {
        HStack(spacing: 0) { ForEach(Tab.allCases, id: \.self) { tabButton($0, wide: false) } }.frame(height: 50).padding(.horizontal, 14)
    }

    private func tabButton(_ t: Tab, wide: Bool) -> some View {
        let on = t == tab
        return Button { Haptics.press(); tab = t } label: {
            VStack(spacing: 3) {
                Image(systemName: t.icon).font(.system(size: wide ? 17 : 19, weight: .medium)).frame(height: wide ? 20 : 22)
                Text(t.title).font(.system(size: wide ? 9.5 : 10.5, weight: .semibold)).lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? Theme.accent : .white.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { if on, wide { RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.accent.opacity(0.16)) } }
            .overlay(alignment: .bottom) { if on, !wide { Capsule().fill(Theme.accent).frame(width: 34, height: 2.5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(t.title).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("tab-\(t.rawValue)")
    }

    // MARK: Hai thanh bên khi máy ngang

    static let edge: CGFloat = 14
    /// Đảo chỉ chiếm tới khoảng 51 pt, trong khi iOS chừa 62 pt.
    static func beside(_ inset: CGFloat) -> CGFloat { min(0, 56 - inset) }
    /// iOS chừa lề như nhau ở hai bên, nhưng tai thỏ chỉ nằm một bên; bên còn lại được dùng gần sát mép.
    private func findNotch() {
        let s = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        if let o = s?.interfaceOrientation, o.isLandscape { withAnimation(.snappy) { notchLeft = o == .landscapeRight } }
    }
    static let rail: CGFloat = 60

    /// Bên trái: trạng thái, các tab và nút sửa.
    private var leftRail: some View {
        VStack(spacing: 0) {
            if let profile {
                Button { tab = .settings } label: {
                    VStack(spacing: 2) {
                        Circle().fill(statusColor).frame(width: 7, height: 7)
                        Text(shortStatus).font(.system(size: 9.5, weight: .medium)).foregroundStyle(statusColor).lineLimit(1).fixedSize()
                    }.frame(maxWidth: .infinity).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                .accessibilityLabel(client.isOnline ? "Online" : "Offline").accessibilityValue("\(title(profile)), \(statusText)").accessibilityIdentifier("status")
            }
            if editing { Spacer(); if let profile { pageMenu(profile) }; Spacer() } else { ForEach(Tab.allCases, id: \.self) { tabButton($0, wide: true) } }
            if tab == .deck, profile != nil { editToggle }
        }.frame(width: Self.rail)
    }

    static let slim: CGFloat = 46

    /// Bên phải chỉ còn: profile đang dùng (chạm để đổi), trang và phím tắt.
    private var rightRail: some View {
        VStack(spacing: 8) {
            if let profile {
                if container != .root { RailButton(icon: "chevron.left", label: "Quay lại", tint: .white) { navigate(.back) }.accessibilityIdentifier("back") }
                profileMenu(profile)
                Spacer(minLength: 0)
                pageDots(profile)
                Spacer(minLength: 0)
            }
            if !editing {
                Notice(compact: true)
                RailButton(icon: "command", label: "Phím tắt") { openShortcuts() }.accessibilityIdentifier("input-shortcuts")
            }
        }.padding(.vertical, 10).frame(width: Self.slim) // tránh góc bo của màn hình
    }

    private func profileMenu(_ p: Profile) -> some View {
        let tint = Color(hex: p.accent)
        return Menu {
            Picker("Profile", selection: .init(get: { p.id }, set: { Haptics.press(); select($0) })) {
                ForEach(client.config.profiles) { q in Label(q.name, systemImage: q.symbol).tag(q.id) }
            }
        } label: {
            Image(systemName: p.symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(.white).frame(width: Self.slim, height: Self.slim)
                .background(tint.opacity(0.28), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.8), lineWidth: 1) }
        }
        .menuOrder(.fixed).accessibilityLabel("Đổi profile").accessibilityValue(p.name).accessibilityIdentifier("profile-menu")
    }

    private func openShortcuts() {
        guard client.isOnline else { client.toast = "Đang ngoại tuyến. Hãy kết nối Mac trước."; return }
        shortcuts = true
    }

    /// Chạm để sang trang kế, tới trang cuối thì quay về đầu. Vuốt trên lưới vẫn dùng được.
    @ViewBuilder private func pageDots(_ p: Profile) -> some View {
        let n = p.pages(in: container).count, i = min(client.view.page, n - 1)
        if n > 1 {
            Button { Haptics.press(); navigate(.page((i + 1) % n)) } label: {
                VStack(spacing: 7) { ForEach(0..<min(n, 8), id: \.self) { Capsule().fill(.white.opacity($0 == i ? 0.9 : 0.28)).frame(width: 6, height: $0 == i ? 18 : 6) } }
                    .animation(.snappy(duration: 0.2), value: i)
                    .frame(width: Self.slim).padding(.vertical, 12).contentShape(Rectangle())
            }.buttonStyle(PressStyle()).accessibilityLabel("Trang \(i + 1) trên \(n)").accessibilityHint("Chạm để sang trang kế").accessibilityIdentifier("page-indicator")
        }
    }

    private var empty: some View {
        VStack(spacing: 16) {
            if client.isOnline {
                ContentUnavailableView("Chưa có profile", systemImage: "square.grid.3x3", description: Text("Tạo profile đầu tiên để bắt đầu."))
                Button("Tạo profile") { client.update(Profile(name: "Profile mới")) }.buttonStyle(.borderedProminent)
            } else {
                ProgressView()
                Text(statusText).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button("Cài đặt") { tab = .settings }
        }
        .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Thanh trên

    private var statusText: String {
        switch client.state {
        case .online: client.macStatus.accessibility ? (client.mac?.name ?? "") : "Mac chưa cấp quyền Accessibility"
        case .connecting: "Đang kết nối…"
        case .offline(let r): "Ngoại tuyến · \(r)"
        case .rejected(let r): r
        case .unpaired: "Chưa ghép đôi"
        }
    }
    private var statusColor: Color {
        switch client.state {
        case .online: client.macStatus.accessibility ? .green : .orange
        case .connecting: .yellow
        default: .red
        }
    }

    private var shortStatus: String {
        switch client.state {
        case .online: client.macStatus.accessibility ? "Đã kết nối" : "Thiếu quyền"
        case .connecting: "Đang nối…"
        case .offline: "Ngoại tuyến"
        case .rejected, .unpaired: "Chưa ghép"
        }
    }

    @ViewBuilder private func lead(_ p: Profile) -> some View {
        if container != .root {
            backButton
            Text(title(p)).font(.headline).lineLimit(1)
        } else {
            BrandMark(size: 26)
            Text("NN \(Text("Deck").foregroundStyle(Theme.accent))").font(.system(size: 17, weight: .bold)).lineLimit(1).fixedSize()
        }
    }

    /// Đảo rộng khoảng 126 pt ở giữa. Nút sửa nằm sát mép phải để không bị che khi đảo nở ra lúc nghe nhạc hay gọi điện.
    private func islandBar(_ p: Profile) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if container != .root {
                    backButton
                    Text(title(p)).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                } else { BrandMark(size: 24).padding(.leading, 6); status(p) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: 134)
            HStack(spacing: 0) {
                if editing { pageMenu(p) } else if container != .root, !client.isOnline { status(p, dotOnly: true) } else { shortcutsButton }
                editToggle
            }.padding(.trailing, 6).frame(maxWidth: .infinity, alignment: .trailing) // tránh góc bo của màn hình
        }
    }

    private func status(_ p: Profile, dotOnly: Bool = false) -> some View {
        Button { tab = .settings } label: {
            HStack(spacing: 5) {
                Circle().fill(statusColor).frame(width: 7, height: 7)
                if !dotOnly { Text(shortStatus).font(.caption.weight(.medium)).foregroundStyle(statusColor).lineLimit(1).fixedSize() }
            }.frame(minWidth: 40, minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel(client.isOnline ? "Online" : "Offline").accessibilityValue("\(title(p)), \(statusText)").accessibilityIdentifier("status")
    }

    @ViewBuilder private func controls(_ p: Profile) -> some View {
        HStack(spacing: 0) {
            if editing { pageMenu(p) } else { shortcutsButton }
            editToggle
        }
    }

    private func title(_ p: Profile) -> String {
        if case .folder(let id) = container, let f = p.folders.first(where: { $0.id == id }) { return f.name }
        return p.name
    }

    private var backButton: some View {
        CircleButton(icon: "chevron.left", label: "Quay lại") { navigate(.back) }.accessibilityIdentifier("back")
    }
    private var shortcutsButton: some View {
        CircleButton(icon: "command", label: "Phím tắt") { openShortcuts() }.accessibilityIdentifier("input-shortcuts")
    }
    private var editToggle: some View {
        CircleButton(icon: editing ? "checkmark" : "pencil", label: editing ? "Xong" : "Sửa", active: editing) {
            withAnimation(.snappy) { editing.toggle() }
        }.accessibilityIdentifier("edit")
    }

    private func pageMenu(_ p: Profile) -> some View {
        let pages = p.pages(in: container), i = min(client.view.page, pages.count - 1)
        return Menu {
            Button("Thêm trang", systemImage: "plus.rectangle") {
                editPages { $0.insert(Page(), at: min(i + 1, $0.count)) }
                withAnimation { client.view.page = i + 1 }
            }
            Button("Đổi tên trang", systemImage: "character.cursor.ibeam") { newName = pages[i].name; renaming = pages[i] }
            if i > 0 { Button("Đưa trang sang trái", systemImage: "arrow.left") { editPages { $0.swapAt(i, i - 1) }; client.view.page = i - 1 } }
            if i < pages.count - 1 { Button("Đưa trang sang phải", systemImage: "arrow.right") { editPages { $0.swapAt(i, i + 1) }; client.view.page = i + 1 } }
            Divider()
            Button("Cài đặt profile", systemImage: "slider.horizontal.3") { sheet = .profileSettings }
            if pages.count > 1 {
                Divider()
                Button("Xoá trang này", systemImage: "trash", role: .destructive) {
                    editPages { $0.remove(at: i) }
                    client.edit(p.id) { $0.pruneFolders() }
                }
            }
        } label: { Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).frame(width: 38, height: 38).background(Theme.surface, in: Circle()) }
            .accessibilityLabel("Trang").accessibilityIdentifier("page-menu")
    }

    private func editPages(_ body: (inout [Page]) -> Void) {
        guard let p = profile else { return }
        client.edit(p.id) { var l = $0.pages(in: container); body(&l); $0.setPages(l, in: container) }
    }

    // MARK: Lưới

    private func pager(_ p: Profile, wide: Bool) -> some View {
        let pages = p.pages(in: container)
        return GeometryReader { g in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, page in
                        grid(p, page, in: g.size, wide: wide).frame(width: g.size.width, height: g.size.height).id(i)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: .init(get: { client.view.page }, set: { if let v = $0 { client.view.page = v } }))
            .scrollDisabled(pages.count < 2)
            // Quầng sáng của hàng trên và hàng dưới được tràn ra ngoài lưới, nhưng trang bên cạnh thì không.
            .scrollClipDisabled().mask { Rectangle().padding(.vertical, -Self.edge).padding(.horizontal, wide ? -3 : 0) }
        }
        .id(container) // vào/ra thư mục là một lưới mới
        .id(p.id)
    }

    private func grid(_ p: Profile, _ page: Page, in size: CGSize, wide: Bool) -> some View {
        // Xoay ngang thì hàng và cột hoán đổi, thứ tự nút giữ nguyên.
        let cols = wide ? p.rows : p.columns, rows = wide ? p.columns : p.rows
        let gap: CGFloat = max(cols, rows) > 5 ? 8 : wide ? 10 : 12, margin: CGFloat = wide ? 0 : 14
        // Nút vuông để logo phủ kín mà không bị cắt; máy ngang được rộng hơn tối đa 10% để lấp hết bề ngang.
        let h = floor(min((size.height - (wide ? 0 : 14) - gap * CGFloat(rows - 1)) / CGFloat(rows), wide ? 170 : 150))
        let w = floor(min((size.width - 2 * margin - gap * CGFloat(cols - 1)) / CGFloat(cols), wide ? h * 1.1 : h))
        let face = CGSize(width: max(w, 20), height: max(wide ? h : min(h, w), 20))
        return VStack(spacing: gap) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: gap) { ForEach(0..<cols, id: \.self) { c in cell(p, page, slot: r * cols + c, face: face) } }
            }
        }
    }

    @ViewBuilder private func cell(_ p: Profile, _ page: Page, slot: Int, face: CGSize) -> some View {
        if let b = page.button(at: slot) {
            if editing { editKey(p, page, b, face) } else { LiveKey(button: b, frame: face) { long in run(b, long: long) } }
        } else {
            EmptyKey(frame: face, editing: editing) { create(p, page, slot) }
                .dropDestination(for: String.self) { ids, _ in drop(ids, p, page, slot) }
                .accessibilityIdentifier("empty-\(slot)")
        }
    }

    private func editKey(_ p: Profile, _ page: Page, _ b: DeckButton, _ face: CGSize) -> some View {
        Button { target = EditTarget(profileID: p.id, buttonID: b.id) } label: {
            KeyFace(button: b, frame: face)
                .overlay(alignment: .topLeading) {
                    Image(systemName: "pencil").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).padding(5)
                        .background(Theme.accent, in: Circle()).offset(x: -4, y: -4)
                }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Sửa", systemImage: "pencil") { target = EditTarget(profileID: p.id, buttonID: b.id) }
            if let f = b.folderID { Button("Mở thư mục", systemImage: "folder") { navigate(.openFolder(f)) } }
            Button(Favorites.shared.contains(b.id) ? "Bỏ khỏi yêu thích" : "Thêm vào yêu thích", systemImage: "star") { Favorites.shared.toggle(b.id) }
            Button("Nhân bản", systemImage: "plus.square.on.square") { client.edit(p.id) { $0.duplicateButton(b.id, in: container) } }
            let pages = p.pages(in: container)
            if pages.count > 1 {
                Menu("Chuyển sang trang", systemImage: "arrow.right.square") {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, dest in
                        if dest.id != page.id {
                            Button("Trang \(i + 1)\(dest.name.isEmpty ? "" : " · \(dest.name)")") {
                                guard let free = dest.firstFreeSlot(capacity: p.capacity) else { client.toast = "Trang \(i + 1) đã đầy."; return }
                                client.edit(p.id) { $0.moveButton(b.id, toPage: dest.id, slot: free) }
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Xoá", systemImage: "trash", role: .destructive) { client.edit(p.id) { $0.deleteButton(b.id) } }
        }
        .draggable(b.id.uuidString) { KeyFace(button: b, frame: face).environment(client) }
        .dropDestination(for: String.self) { ids, _ in drop(ids, p, page, b.slot) }
        .accessibilityLabel("Sửa \(b.title)")
        .accessibilityIdentifier("editkey-\(b.title)")
    }

    private func drop(_ ids: [String], _ p: Profile, _ page: Page, _ slot: Int) -> Bool {
        guard editing, let id = ids.first.flatMap(UUID.init), p.button(id) != nil else { return false }
        withAnimation(.snappy) { client.edit(p.id) { $0.moveButton(id, toPage: page.id, slot: slot) } }
        Haptics.press()
        return true
    }

    private func create(_ p: Profile, _ page: Page, _ slot: Int) {
        Haptics.long()
        let b = DeckButton.blank(slot)
        client.edit(p.id) { $0.addButton(b, pageID: page.id) }
        target = EditTarget(profileID: p.id, buttonID: b.id, isNew: true)
    }

    // MARK: Trang và profile

    @ViewBuilder private func pageBar(_ p: Profile) -> some View {
        let pages = p.pages(in: container), i = min(client.view.page, pages.count - 1)
        HStack(spacing: 14) {
            if pages.count > 1 {
                Button { navigate(.previousPage) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 28) }
                    .disabled(i == 0).accessibilityLabel("Trang trước").accessibilityIdentifier("page-prev")
                HStack(spacing: 6) {
                    ForEach(pages.indices, id: \.self) { k in
                        Capsule().fill(.white.opacity(k == i ? 0.9 : 0.25)).frame(width: k == i ? 16 : 6, height: 6)
                    }
                    if !pages[i].name.isEmpty { Text(pages[i].name).font(.caption2.weight(.medium)).foregroundStyle(.secondary).lineLimit(1) }
                }
                .animation(.snappy(duration: 0.2), value: i)
                .accessibilityElement(children: .ignore).accessibilityLabel("Trang \(i + 1) trên \(pages.count)").accessibilityIdentifier("page-indicator")
                Button { navigate(.nextPage) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 28) }
                    .disabled(i == pages.count - 1).accessibilityLabel("Trang sau").accessibilityIdentifier("page-next")
            }
        }
        .font(.system(size: 13, weight: .bold)).foregroundStyle(.white).frame(height: 26)
    }

    /// Đổi profile bằng một chạm; profile đang dùng hiện cả tên.
    private func strip(_ p: Profile) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(client.config.profiles) { q in
                        let on = q.id == p.id, tint = Color(hex: q.accent)
                        Button { Haptics.press(); select(q.id) } label: {
                            HStack(spacing: 7) {
                                Image(systemName: q.symbol).font(.system(size: 16, weight: .medium))
                                if on { Text(q.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize() }
                            }
                            .foregroundStyle(on ? .white : .white.opacity(0.55))
                            .padding(.horizontal, on ? 14 : 0).frame(minWidth: 42).frame(height: 38)
                            .background(on ? tint.opacity(0.28) : Theme.surface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                            .overlay { if on { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(tint.opacity(0.8), lineWidth: 1) } }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle()).id(q.id)
                        .accessibilityLabel(q.name).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("profile-\(q.name)")
                    }
                }
                .padding(.horizontal, 6)
            }
            .scrollIndicators(.hidden)
            .mask { HStack(spacing: 0) { fade(.leading).frame(width: 6); Color.black; fade(.trailing).frame(width: 22) } }
            .padding(.horizontal, 8)
            .onChange(of: p.id, initial: true) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .frame(height: 42)
    }
    /// Mờ dần ra phía mép.
    private func fade(_ e: UnitPoint) -> some View { LinearGradient(colors: [.clear, .black], startPoint: e, endPoint: UnitPoint(x: 1 - e.x, y: 1 - e.y)) }

    // MARK: Hành vi

    /// Cấu hình có từ trước chưa có profile TAB: thêm đúng một lần. Người dùng xoá đi thì không tự thêm lại.
    /// Siri gọi: vào thẳng cuộc trò chuyện, chờ Mac nối xong nếu cần.
    private func siri() {
        guard SiriRequest.shared.talk else { return }
        RestScreen.shared.end()
        if talk == nil { talk = Conversation(client) }
        tab = .assistant
        guard client.isOnline else { return }
        SiriRequest.shared.talk = false
        Task { try? await Task.sleep(for: .milliseconds(600)); await talk?.start() }
    }

    /// Một lần duy nhất: xếp lại các profile mẫu chưa từng sửa. Mac sao lưu trước, và profile đã sửa thì giữ nguyên.
    private func redesignOnce() {
        let d = UserDefaults.standard, key = "redesigned2026"
        guard client.isOnline, !client.apps.isEmpty, !d.bool(forKey: key), !client.config.profiles.isEmpty else { return }
        d.set(true, forKey: key)
        client.makeBackup()
        let old = client.config.profiles
        old.compactMap(SampleProfiles.redesigned).forEach { client.update($0) }
        for p in old where SampleProfiles.isUnusedLightroom(p, installed: client.apps) { client.deleteProfile(p.id) }
        client.view = client.view.validated(in: client.config)
    }

    private func addTabsProfileOnce() {
        let d = UserDefaults.standard, key = "addedTabsProfile"
        guard !d.bool(forKey: key), !client.config.profiles.isEmpty else { return }
        d.set(true, forKey: key)
        guard !client.config.profiles.contains(where: { $0.name == "TAB" }) else { return }
        var ids = client.config.profiles.map(\.id)
        let p = SampleProfiles.tabs()
        client.update(p)
        ids.insert(p.id, at: min(1, ids.count))
        client.reorderProfiles(ids)
    }

    private func select(_ id: UUID) {
        guard client.view.profileID != id || container != .root else { return }
        client.view = ViewState(profileID: id)
    }

    private func switchTo(app: String) {
        guard autoSwitch, !editing, target == nil, sheet == nil else { return }
        let a = app.lowercased()
        let match = client.config.profiles.first { p in
            guard let l = p.linkedApp?.lowercased(), !l.isEmpty else { return false }
            return a == l || a.hasPrefix(l + ".")
        }
        if let match, match.id != client.view.profileID { select(match.id) }
    }

    private func run(_ b: DeckButton, long: Bool, owner: UUID? = nil) {
        let steps = long ? b.activeLongPress : b.activeActions
        guard !steps.isEmpty else { client.toast = "Nút này chưa có action. Bấm bút chì để sửa."; return }
        if case .running = client.runs[b.id] { client.cancel(button: b.id); return }
        if steps.allSatisfy(\.action.isNavigation) { // không cần Mac, chạy được cả khi ngoại tuyến
            if let owner { select(owner); tab = .deck }
            for s in steps { if case .navigate(let n) = s.action { navigate(n) } }
            return
        }
        if b.needsConfirmation(longPress: long) { confirming = (b, long, owner); return }
        client.press(b, gesture: long ? .long : .tap, in: owner)
    }

    private func navigate(_ n: Navigation) {
        guard let p = profile else { return }
        let last = p.pages(in: container).count - 1
        withAnimation(.snappy(duration: 0.28)) {
            switch n {
            case .nextPage: client.view.page = min(client.view.page + 1, last)
            case .previousPage: client.view.page = max(client.view.page - 1, 0)
            case .page(let i): client.view.page = i.clamped(to: 0...last)
            case .back: if !client.view.folderPath.isEmpty { client.view = ViewState(profileID: p.id, folderPath: client.view.folderPath.dropLast()) }
            case .openFolder(let id):
                guard p.folders.contains(where: { $0.id == id }) else { client.toast = "Thư mục không còn tồn tại."; return }
                client.view = ViewState(profileID: p.id, folderPath: client.view.folderPath + [id])
            case .profile(let id):
                if client.config.profile(id) != nil { select(id) } else { client.toast = "Profile không còn tồn tại." }
            }
        }
    }
}

/// Ba lớp xếp chồng, dấu hiệu của NN Deck.
struct BrandMark: View {
    let size: CGFloat
    var body: some View {
        Image(systemName: "square.stack.3d.up.fill").font(.system(size: size * 0.86, weight: .semibold))
            .foregroundStyle(LinearGradient(colors: [Color(hex: "#3FC6FF"), Color(hex: "#1F5BFF")], startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }
}

private struct EmptyKey: View {
    let frame: CGSize, editing: Bool, create: () -> Void
    private var size: CGFloat { min(frame.width, frame.height) }
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
            .fill(.white.opacity(editing ? 0.05 : 0.025))
            .overlay {
                if editing {
                    RoundedRectangle(cornerRadius: size * 0.2, style: .continuous).strokeBorder(.white.opacity(0.18), style: .init(lineWidth: 1.5, dash: [5, 5]))
                    Image(systemName: "plus").font(.system(size: size * 0.2, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: frame.width, height: frame.height)
            .contentShape(Rectangle())
            .onTapGesture { if editing { create() } }
            .onLongPressGesture(minimumDuration: 0.5, perform: create)
            .accessibilityElement().accessibilityLabel("Ô trống").accessibilityHint("Giữ để tạo nút").accessibilityAddTraits(.isButton)
    }
}

struct CircleButton: View {
    let icon: String, label: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 38, height: 38).background(active ? Theme.accent : Theme.surface, in: Circle())
                .padding(3).contentShape(Rectangle()) // vùng chạm 44pt
        }
        .buttonStyle(PressStyle()).accessibilityLabel(label)
    }
}
