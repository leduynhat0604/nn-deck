import AppKit
import NNDeckAgentCore
import NNDeckKit
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    let model: AgentModel
    enum Section: String, CaseIterable, Identifiable {
        case overview = "Tổng quan", devices = "Thiết bị", profiles = "Profile", security = "Bảo mật", log = "Nhật ký"
        var id: Self { self }
        var icon: String {
            switch self {
            case .overview: "gauge.with.dots.needle.50percent"
            case .devices: "iphone"
            case .profiles: "square.grid.3x3"
            case .security: "lock.shield"
            case .log: "list.bullet.rectangle"
            }
        }
    }
    @State private var section: Section? = .overview

    var body: some View {
        if let server = model.server {
            NavigationSplitView {
                List(Section.allCases, selection: $section) { Label($0.rawValue, systemImage: $0.icon) }
                    .navigationSplitViewColumnWidth(180)
            } detail: {
                Group {
                    switch section ?? .overview {
                    case .overview: OverviewPane(model: model, server: server)
                    case .devices: DevicesPane(model: model, server: server)
                    case .profiles: ProfilesPane(store: server.config)
                    case .security: SecurityPane(model: model)
                    case .log: LogPane(server: server)
                    }
                }
                .navigationTitle((section ?? .overview).rawValue)
            }
            .frame(minWidth: 720, minHeight: 480)
        } else {
            ContentUnavailableView("Không khởi động được", systemImage: "exclamationmark.triangle", description: Text(model.fatalError ?? ""))
                .frame(minWidth: 480, minHeight: 300)
        }
    }
}

// MARK: Tổng quan

private struct OverviewPane: View {
    @Bindable var model: AgentModel
    let server: AgentServer

    private var listening: (String, Bool) {
        switch server.listenState {
        case .listening(let p): ("Đang chạy ở cổng \(p)", true)
        case .starting: ("Đang khởi động…", true)
        case .stopped: ("Đã dừng", false)
        case .failed(let m): (m, false)
        }
    }

    var body: some View {
        Form {
            if model.updateReady {
                Section { HStack { Label("Đã có bản mới", systemImage: "arrow.down.circle.fill"); Spacer(); Button("Khởi động lại NN Deck") { model.restartForUpdate() }.buttonStyle(.borderedProminent) } }
            }
            Section("Trạng thái") {
                StatusRow(ok: listening.1, title: "Máy chủ", detail: listening.0)
                StatusRow(ok: model.isOnline, title: "iPhone", detail: model.isOnline ? "Đang kết nối" : "Chưa có thiết bị nào kết nối")
                StatusRow(ok: model.accessibility, title: "Quyền Accessibility",
                          detail: model.accessibility ? "Đã cấp" : "Cần quyền này để gửi phím tắt và gõ chữ") {
                    if !model.accessibility {
                        Button("Cấp quyền…") { model.requestAccessibility(); model.openAccessibilitySettings() }
                    }
                }
            }
            if let w = server.pairing { PairingCard(window: w, server: server, model: model) }
            Section {
                ForEach(LocalAddress.all, id: \.self) { a in
                    LabeledContent("Địa chỉ IP") { Text(a).textSelection(.enabled).monospacedDigit() }
                }
            } header: { Text("Kết nối thủ công") } footer: {
                Text("Dùng khi iPhone không tự tìm thấy Mac. Trên iPhone, chọn “Nhập địa chỉ IP”.")
            }
            Section("Tuỳ chọn") { Toggle("Tự khởi động cùng macOS", isOn: $model.launchAtLogin) }
        }
        .formStyle(.grouped)
    }
}

private struct StatusRow<Accessory: View>: View {
    let ok: Bool, title: String, detail: String
    @ViewBuilder var accessory: Accessory
    init(ok: Bool, title: String, detail: String, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.ok = ok; self.title = title; self.detail = detail; self.accessory = accessory()
    }
    var body: some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading) { Text(title); Text(detail).font(.caption).foregroundStyle(.secondary) }
            Spacer()
            accessory
        }
    }
}

private struct PairingCard: View {
    let window: PairingWindow, server: AgentServer, model: AgentModel
    var body: some View {
        Section("Ghép đôi iPhone") {
            VStack(spacing: 10) {
                Text("Mở NN Deck trên iPhone, chọn Mac này rồi nhập mã").foregroundStyle(.secondary)
                Text(window.pin.prefix(3) + " " + window.pin.suffix(3))
                    .font(.system(size: 46, weight: .semibold, design: .rounded)).monospacedDigit().textSelection(.enabled)
                    .accessibilityLabel("Mã PIN \(window.pin.map(String.init).joined(separator: " "))")
                HStack(spacing: 4) {
                    Text("Hết hạn sau")
                    Text(timerInterval: Date()...max(window.expires, Date()), countsDown: true).monospacedDigit()
                    if window.attemptsLeft < 5 { Text("· còn \(window.attemptsLeft) lần thử") }
                }.font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Tạo mã khác") { model.beginPairing() }
                    Button("Đóng ghép đôi") { server.endPairing() }
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 6)
        }
    }
}

enum LocalAddress {
    static var all: [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var out: [String] = [], p = list
        while let i = p {
            defer { p = i.pointee.ifa_next }
            guard let a = i.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET),
                  String(cString: i.pointee.ifa_name).hasPrefix("en") else { continue }
            var h = [CChar](repeating: 0, count: 64)
            getnameinfo(a, socklen_t(a.pointee.sa_len), &h, 64, nil, 0, NI_NUMERICHOST)
            out.append(String(cString: h))
        }
        return out
    }
}

// MARK: Thiết bị

private struct DevicesPane: View {
    let model: AgentModel, server: AgentServer
    @State private var revoking: PairedDevice?

    var body: some View {
        Form {
            if let w = server.pairing { PairingCard(window: w, server: server, model: model) }
            else { Section { Button("Ghép thiết bị mới…", systemImage: "plus") { model.beginPairing() } } }
            Section("Đã ghép đôi") {
                if server.devices.devices.isEmpty { Text("Chưa có thiết bị nào.").foregroundStyle(.secondary) }
                ForEach(server.devices.devices) { d in
                    HStack {
                        Image(systemName: "iphone").foregroundStyle(server.online[d.id] != nil ? .green : .secondary)
                        VStack(alignment: .leading) {
                            Text(d.name)
                            Text(server.online[d.id] != nil ? "Đang kết nối"
                                 : d.lastSeen.map { "Lần cuối: \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Chưa kết nối")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Thu hồi quyền", role: .destructive) { revoking = d }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Thu hồi quyền của \(revoking?.name ?? "")?", isPresented: .init(get: { revoking != nil }, set: { if !$0 { revoking = nil } })) {
            Button("Thu hồi", role: .destructive) { if let d = revoking { server.revoke(d.id) } }
        } message: { Text("Thiết bị bị ngắt ngay và phải ghép đôi lại bằng mã PIN mới.") }
    }
}

// MARK: Profile

private struct ProfilesPane: View {
    let store: ConfigStore
    @State private var error: String?
    @State private var deleting: Profile?
    @State private var restoring: Data?

    private func attempt(_ body: () throws -> Void) { do { try body() } catch { self.error = error.localizedDescription } }

    private func save(_ a: DeckArchive) {
        let p = NSSavePanel()
        p.nameFieldStringValue = a.suggestedFilename
        p.allowedContentTypes = [.json]
        if p.runModal() == .OK, let u = p.url { attempt { try a.encoded().write(to: u, options: .atomic) } }
    }
    private func pick() -> Data? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]
        guard p.runModal() == .OK, let u = p.url else { return nil }
        do { return try Data(contentsOf: u) } catch { self.error = error.localizedDescription; return nil }
    }

    var body: some View {
        List {
            Section {
                ForEach(store.config.profiles) { p in
                    HStack(spacing: 12) {
                        Image(systemName: p.symbol).font(.title3).frame(width: 30)
                        VStack(alignment: .leading) {
                            Text(p.name).fontWeight(.medium)
                            Text("\(p.pages.count) trang · \(p.allButtons.count) nút · lưới \(p.columns)×\(p.rows)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu {
                            Button("Xuất ra tệp JSON…") { save(store.export([p.id])) }
                            Button("Nhân bản") { attempt { try store.duplicate(p.id) } }
                            Divider()
                            Button("Xoá…", role: .destructive) { deleting = p }
                        } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                    }.padding(.vertical, 3)
                }
                .onMove { from, to in
                    var ids = store.config.profiles.map(\.id)
                    ids.move(fromOffsets: from, toOffset: to)
                    attempt { try store.reorder(ids) }
                }
            } footer: { Text("Chỉnh sửa nút trực tiếp trên iPhone. Thay đổi được lưu và đồng bộ tự động.").foregroundStyle(.secondary) }
            Section("Bản sao lưu tự động") {
                ForEach(store.backups().prefix(8)) { b in
                    HStack {
                        Text(b.date.formatted(date: .abbreviated, time: .standard))
                        Text("\(b.profiles) profile").foregroundStyle(.secondary)
                        Spacer()
                        Button("Khôi phục") { attempt { try store.restoreBackup(b.id) } }
                    }
                }
            }
        }
        .toolbar {
            Menu("Thêm", systemImage: "plus") {
                Button("Profile trống") { attempt { _ = try store.save(Profile(name: "Profile mới")) } }
                Menu("Từ mẫu") {
                    ForEach(SampleProfiles.all()) { p in Button(p.name) { attempt { try store.addSamples([p]) } } }
                }
                Button("Nhập từ tệp…") { if let d = pick() { attempt { try store.importArchive(d) } } }
            }
            Menu("Sao lưu", systemImage: "externaldrive") {
                Button("Sao lưu ngay") { attempt { try store.makeBackup() } }
                Button("Xuất toàn bộ cấu hình…") { save(store.export(nil)) }
                Button("Khôi phục từ tệp…") { restoring = pick() }
            }
        }
        .alert("Có lỗi", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {} message: { Text(error ?? "") }
        .confirmationDialog("Xoá profile \(deleting?.name ?? "")?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Xoá", role: .destructive) { if let p = deleting { attempt { try store.delete(p.id) } } }
        } message: { Text("Một bản sao lưu được tạo trước khi xoá.") }
        .confirmationDialog("Thay toàn bộ profile bằng nội dung tệp?", isPresented: .init(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
            Button("Khôi phục", role: .destructive) { if let d = restoring { attempt { try store.restore(archive: d) } } }
        } message: { Text("Cấu hình hiện tại được sao lưu trước.") }
    }
}

// MARK: Bảo mật

private struct SecurityPane: View {
    @Bindable var model: AgentModel
    var body: some View {
        Form {
            Section {
                Toggle("Cho phép chạy Shell và AppleScript", isOn: $model.scriptsAllowed)
            } footer: {
                Text("Mặc định tắt. Khi bật, mỗi script mới vẫn phải được bạn duyệt trên Mac này, và phải duyệt lại nếu nội dung thay đổi.")
            }
            Section("Script đã duyệt") {
                if model.approved.isEmpty { Text("Chưa có script nào.").foregroundStyle(.secondary) }
                ForEach(model.approved.sorted { $0.value < $1.value }, id: \.key) { id, text in
                    HStack {
                        Text(text).font(.system(.caption, design: .monospaced)).lineLimit(2)
                        Spacer()
                        Button("Bỏ duyệt") { model.forgetApproval(id) }
                    }
                }
            }
            Section("Cách NN Deck bảo vệ Mac") {
                Label("Chỉ iPhone đã ghép đôi bằng mã PIN mới gửi được lệnh.", systemImage: "iphone.badge.checkmark")
                Label("Mọi dữ liệu trong Wi-Fi được mã hoá, khoá lưu trong Keychain.", systemImage: "lock.fill")
                Label("Lệnh cũ hoặc bị phát lại sẽ bị bỏ qua.", systemImage: "clock.badge.xmark")
            }
        }.formStyle(.grouped)
    }
}

// MARK: Nhật ký

private struct LogPane: View {
    let server: AgentServer
    var body: some View {
        List(server.log.reversed()) { e in
            HStack(alignment: .firstTextBaseline) {
                Text(e.date.formatted(date: .omitted, time: .standard)).monospacedDigit().foregroundStyle(.secondary)
                Text(e.text).foregroundStyle(e.isError ? .orange : .primary).textSelection(.enabled)
            }.font(.callout)
        }
        .overlay { if server.log.isEmpty { ContentUnavailableView("Chưa có hoạt động", systemImage: "list.bullet") } }
    }
}
