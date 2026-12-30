import NNDeckKit
import SwiftUI

struct SettingsView: View {
    @Environment(DeckClient.self) private var client
    @AppStorage("haptics") private var haptics = true
    @AppStorage("showNames") private var showNames = false
    @AppStorage("keepAwake") private var keepAwake = true
    @AppStorage(RestScreen.Key.on) private var restOn = true
    @AppStorage("autoSwitch") private var autoSwitch = true
    @State private var export: DeckArchive?
    @State private var importing = false
    @State private var forgetting = false
    @State private var address = false
    @State private var restoring: BackupInfo?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { CustomKeysView() } label: { Label("Phím tuỳ chỉnh", systemImage: "square.grid.3x3.square") }.accessibilityIdentifier("custom-keys")
                    NavigationLink { RestSettingsView() } label: { Label("Màn hình nghỉ", systemImage: "photo.on.rectangle.angled") }.accessibilityIdentifier("rest-settings")
                }
                Section("Kết nối") {
                    LabeledContent("Mac", value: client.mac?.name ?? "—")
                    LabeledContent("Trạng thái") { Text(client.isOnline ? "Online qua \(client.route?.title ?? "mạng")" : "Offline").foregroundStyle(client.isOnline ? .green : .orange) }
                    NavigationLink("Chẩn đoán kết nối") { DiagnosticsView() }.accessibilityIdentifier("diagnostics")
                    Button("Đặt địa chỉ IP thủ công…") { address = true }
                    if client.mac?.manual == true { Button("Quay lại tự động tìm Mac") { client.setManualAddress(host: nil, port: 0) } }
                    Button("Quên Mac này", role: .destructive) { forgetting = true }.accessibilityIdentifier("forget")
                }
                Section("Giao diện") {
                    Toggle("Hiện tên dưới logo", isOn: $showNames).accessibilityIdentifier("show-names")
                    NavigationLink { RGBSettingsView() } label: { Label("Đèn RGB", systemImage: "light.strip.2") }.accessibilityIdentifier("rgb-settings")
                }
                Section {
                    Toggle("Giữ màn hình luôn sáng", isOn: $keepAwake).disabled(restOn)
                } footer: { if restOn { Text("Màn hình nghỉ đang bật nên màn hình luôn được giữ sáng.") } }
                Section("Sử dụng") {
                    Toggle("Rung khi bấm", isOn: $haptics)
                    Toggle("Tự đổi profile theo ứng dụng trên Mac", isOn: $autoSwitch)
                }
                Section {
                    Button("Xuất toàn bộ cấu hình", systemImage: "square.and.arrow.up") { do { export = try client.export(client.config.profiles, kind: .backup) } catch { client.toast = error.localizedDescription } }
                    Button("Nhập từ tệp", systemImage: "square.and.arrow.down") { importing = true }
                    if client.isOnline {
                        Button("Sao lưu trên Mac ngay", systemImage: "externaldrive.badge.plus") { client.makeBackup() }
                        ForEach(client.backups.prefix(6)) { b in
                            Button { restoring = b } label: { LabeledContent(b.date.formatted(date: .abbreviated, time: .shortened), value: "\(b.profiles) profile") }.foregroundStyle(.primary)
                        }
                    }
                } header: { Text("Sao lưu") } footer: { Text("Mac tự lưu mọi thay đổi và giữ 30 bản sao lưu gần nhất. Chạm một bản để khôi phục.") }
                Section { LabeledContent("Phiên bản", value: "iPhone \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") · Mac \(client.agentVersion.isEmpty ? "?" : client.agentVersion)") }
            }
            .navigationTitle("Cài đặt").navigationBarTitleDisplayMode(.inline)
            .exporter($export) { client.toast = $0 }
            .importer($importing, client: client)
            .sheet(isPresented: $address) { AddressView(host: client.mac?.host ?? "", port: "\(client.mac?.port ?? NNDeckInfo.defaultPort)") { h, p in client.setManualAddress(host: h, port: p); address = false } }
            .confirmationDialog("Quên Mac này?", isPresented: $forgetting, titleVisibility: .visible) {
                Button("Quên", role: .destructive) { client.forget() }
            } message: { Text("Bạn cần nhập mã PIN mới để kết nối lại. Cấu hình vẫn còn trên Mac.") }
            .confirmationDialog("Khôi phục bản này?", isPresented: .init(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), titleVisibility: .visible) {
                Button("Khôi phục", role: .destructive) { if let r = restoring { client.restoreBackup(r.id) } }
            } message: { Text("Cấu hình hiện tại được sao lưu trước.") }
            .onAppear { client.requestBackups() }
        }
    }
}

struct DiagnosticsView: View {
    @Environment(DeckClient.self) private var client
    private var stats: String {
        let l = client.latencyMs
        guard !l.isEmpty else { return "—" }
        let s = l.sorted()
        return String(format: "%.0f ms (thấp nhất %.0f, cao nhất %.0f)", s[s.count / 2], s[0], s[s.count - 1])
    }
    var body: some View {
        List {
            Section("Kết nối") {
                row("Mạng tới Mac", client.isOnline, client.isOnline ? "Online" : reason)
                LabeledContent("Đang dùng đường", value: client.route?.title ?? "—")
                LabeledContent("Địa chỉ", value: client.mac.map { "\($0.host ?? "tự tìm"):\($0.port)" } ?? "—")
                LabeledContent("Độ trễ khứ hồi", value: stats).accessibilityIdentifier("latency")
                LabeledContent("Số lần nối lại", value: "\(client.reconnects)")
                row("Tìm thấy qua Bonjour", client.discovered.contains { $0.id == client.mac?.serverID }, client.discovered.map(\.name).joined(separator: ", "))
                Button("Kết nối lại ngay") { client.reconnect() }
            }
            Section {
                ForEach(RouteKind.allCases, id: \.self) { k in
                    HStack {
                        Image(systemName: client.route == k && client.isOnline ? "checkmark.circle.fill" : "circle").foregroundStyle(client.route == k && client.isOnline ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 2) { Text(k.title); Text(k.detail).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Text(client.isOnline ? (client.route == k ? "Đang dùng" : "Dự phòng") : client.routeResults[k] ?? "Chưa thử").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("route-\(k.rawValue)")
                }
            } header: { Text("Các đường kết nối") } footer: { Text("NN Deck thử các đường gần như cùng lúc và dùng đường nối được trước. Khi đường đó đứt, app tự chuyển sang đường khác.") }
            Section("Mac") {
                row("Quyền Accessibility", client.macStatus.accessibility, client.macStatus.accessibility ? "Đã cấp" : "Mở NN Deck trên Mac để cấp quyền")
                LabeledContent("Chạy script", value: client.macStatus.scriptsAllowed ? "Bật" : "Tắt")
                LabeledContent("Ứng dụng phía trước", value: client.macStatus.frontApp ?? "—")
            }
            Section("Đồng bộ") { row("Thay đổi trên iPhone", !client.replica.hasPendingChanges, client.replica.hasPendingChanges ? "Đang chờ gửi tới Mac" : "Đã lưu trên Mac") }
            Section("Nhật ký") {
                ForEach(Array(client.events.suffix(40).reversed().enumerated()), id: \.offset) { Text($1).font(.caption.monospaced()).textSelection(.enabled) }
            }
        }
        .navigationTitle("Chẩn đoán")
    }
    private var reason: String {
        switch client.state { case .offline(let r), .rejected(let r): r; case .connecting: "Đang kết nối"; default: "" }
    }
    private func row(_ t: String, _ ok: Bool, _ d: String) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill").foregroundStyle(ok ? .green : .orange)
            Text(t)
            Spacer()
            Text(d).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}
