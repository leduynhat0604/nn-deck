import NNDeckKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Tệp JSON để chia sẻ hoặc lưu vào Tệp.
struct JSONFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(_ d: Data) { data = d }
    init(configuration c: ReadConfiguration) throws { data = c.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

extension View {
    /// Xuất tệp JSON, dùng chung cho profile và sao lưu.
    func exporter(_ a: Binding<DeckArchive?>, onError: @escaping (String) -> Void) -> some View {
        fileExporter(isPresented: .init(get: { a.wrappedValue != nil }, set: { if !$0 { a.wrappedValue = nil } }),
                     document: a.wrappedValue.flatMap { try? JSONFile($0.encoded()) }, contentType: .json,
                     defaultFilename: a.wrappedValue?.suggestedFilename) { if case .failure(let e) = $0 { onError(e.localizedDescription) } }
    }
    func importer(_ shown: Binding<Bool>, client: DeckClient) -> some View {
        fileImporter(isPresented: shown, allowedContentTypes: [.json]) { r in
            do {
                let u = try r.get()
                guard u.startAccessingSecurityScopedResource() else { client.toast = "Không mở được tệp."; return }
                defer { u.stopAccessingSecurityScopedResource() }
                let n = try client.importArchive(Data(contentsOf: u)).count
                client.toast = "Đã nhập \(n) profile."
            } catch { client.toast = error.localizedDescription }
        }
    }
}

struct ProfilesView: View {
    @Environment(DeckClient.self) private var client
    let select: (UUID) -> Void
    @State private var export: DeckArchive?
    @State private var importing = false
    @State private var deleting: Profile?
    @State private var opened: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(client.config.profiles) { p in
                        HStack(spacing: 4) {
                          Button { select(p.id) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: p.symbol).foregroundStyle(.white).frame(width: 40, height: 40)
                                    .background(Color(hex: p.accent).opacity(0.5), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                VStack(alignment: .leading) {
                                    Text(p.name).font(.body.weight(.medium))
                                    Text("\(p.pages.count) trang · \(p.allButtons.count) nút").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if p.id == client.view.profileID { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
                            }.contentShape(Rectangle())
                          }
                          .buttonStyle(.plain).accessibilityIdentifier("pick-\(p.name)")
                          Button { opened = p.id } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .buttonStyle(.borderless).accessibilityLabel("Cài đặt \(p.name)").accessibilityIdentifier("edit-\(p.name)")
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button("Xoá", systemImage: "trash") { deleting = p }.tint(.red)
                            Button("Nhân bản", systemImage: "plus.square.on.square") { duplicate(p) }.tint(.blue)
                        }
                        .contextMenu {
                            Button("Nhân bản", systemImage: "plus.square.on.square") { duplicate(p) }
                            Button("Xuất tệp JSON", systemImage: "square.and.arrow.up") { share(p) }
                            Button("Xoá", systemImage: "trash", role: .destructive) { deleting = p }
                        }
                    }
                    .onMove { f, t in
                        var ids = client.config.profiles.map(\.id)
                        ids.move(fromOffsets: f, toOffset: t)
                        client.reorderProfiles(ids)
                    }
                } footer: { Text("Giữ và kéo để đổi thứ tự.") }
            }
            .navigationDestination(item: $opened) { ProfileSettingsView(id: $0) }
            .navigationTitle("Profile").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Profile trống", systemImage: "plus") {
                            let p = Profile(name: "Profile mới")
                            client.update(p)
                            client.view = ViewState(profileID: p.id)
                        }.accessibilityIdentifier("new-profile")
                        Menu("Từ mẫu", systemImage: "square.grid.3x3") {
                            ForEach(SampleProfiles.all()) { p in Button(p.name, systemImage: p.symbol) { client.update(p.duplicated()) } }
                        }
                        Button("Nhập từ tệp JSON", systemImage: "square.and.arrow.down") { importing = true }
                    } label: { Image(systemName: "plus") }.accessibilityIdentifier("add-profile")
                }
            }
            .exporter($export) { client.toast = $0 }
            .importer($importing, client: client)
            .confirmationDialog("Xoá \(deleting?.name ?? "")?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Xoá profile", role: .destructive) { if let d = deleting { client.deleteProfile(d.id) } }
            } message: { Text("Mac tự tạo một bản sao lưu trước khi xoá.") }
        }
    }

    private func duplicate(_ p: Profile) { client.update(p.duplicated(name: p.name + " (bản sao)")) }
    private func share(_ p: Profile) { do { export = try client.export([p], kind: .profile) } catch { client.toast = error.localizedDescription } }
}

struct ProfileSettingsView: View {
    let id: UUID
    var showsDone = false
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var photo: PhotosPickerItem?
    @State private var export: DeckArchive?
    @State private var pickSymbol = false
    @State private var pickApp = false

    private func bind<T>(_ k: WritableKeyPath<Profile, T>, _ fallback: T) -> Binding<T> {
        .init(get: { client.config.profile(id)?[keyPath: k] ?? fallback }, set: { v in client.edit(id) { $0[keyPath: k] = v } })
    }
    private func color(_ k: WritableKeyPath<Profile, String>) -> Binding<Color> {
        .init(get: { Color(hex: client.config.profile(id)?[keyPath: k] ?? "#4C8DFF") }, set: { v in client.edit(id) { $0[keyPath: k] = v.hexString } })
    }

    var body: some View {
        if let p = client.config.profile(id) {
            Form {
                Section("Chung") {
                    TextField("Tên", text: bind(\.name, "")).accessibilityIdentifier("profile-name")
                    Button { pickSymbol = true } label: { LabeledContent("Biểu tượng") { Image(systemName: p.symbol) } }.foregroundStyle(.primary)
                    ColorPicker("Màu nhấn", selection: color(\.accent), supportsOpacity: false)
                }
                Section {
                    Stepper("Hàng: \(p.rows)", value: .init(get: { p.rows }, set: { v in client.edit(id) { $0.resizeGrid(rows: v, columns: $0.columns) } }), in: Profile.rowRange).accessibilityIdentifier("rows")
                    Stepper("Cột: \(p.columns)", value: .init(get: { p.columns }, set: { v in client.edit(id) { $0.resizeGrid(rows: $0.rows, columns: v) } }), in: Profile.columnRange).accessibilityIdentifier("columns")
                } header: { Text("Lưới (chiều dọc)") } footer: { Text("Khi thu nhỏ lưới, nút thừa được chuyển sang trang mới, không bị xoá. Xoay ngang thì hàng và cột hoán đổi.") }
                Section("Nền") {
                    Picker("Kiểu", selection: bind(\.background.style, .glow)) { Text("Trơn").tag(Background.Style.plain); Text("Ánh sáng").tag(Background.Style.glow); Text("Hình ảnh").tag(Background.Style.image) }.pickerStyle(.segmented)
                    ColorPicker("Màu nền", selection: color(\.background.color), supportsOpacity: false)
                    PhotosPicker("Chọn ảnh nền…", selection: $photo, matching: .images)
                }
                Section {
                    Button { pickApp = true } label: { LabeledContent("Ứng dụng") { Text(p.linkedApp ?? "Không có").lineLimit(1) } }.foregroundStyle(.primary)
                    if p.linkedApp != nil {
                        Toggle("Đưa ứng dụng lên trước khi gửi phím", isOn: bind(\.focusLinkedApp, true))
                        Button("Bỏ gắn ứng dụng", role: .destructive) { client.edit(id) { $0.linkedApp = nil } }
                    }
                } header: { Text("Gắn với ứng dụng") } footer: { Text("Profile tự mở khi bạn chuyển sang ứng dụng này trên Mac. Phím tắt chỉ được gửi khi ứng dụng đang mở.") }
                Section {
                    Button("Xuất ra tệp JSON", systemImage: "square.and.arrow.up") { do { export = try client.export([p], kind: .profile) } catch { client.toast = error.localizedDescription } }
                    Button("Nhân bản", systemImage: "plus.square.on.square") { client.update(p.duplicated(name: p.name + " (bản sao)")); client.toast = "Đã nhân bản." }
                }
            }
            .navigationTitle(p.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { if showsDone { ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } } } }
            .exporter($export) { client.toast = $0 }
            .sheet(isPresented: $pickSymbol) { SymbolPicker { s in client.edit(id) { $0.symbol = s } } }
            .sheet(isPresented: $pickApp) { AppPicker { a in client.edit(id) { $0.linkedApp = a.bundleID } } }
            .onChange(of: photo) { _, item in
                guard let item else { return }
                Task {
                    guard let d = try? await item.loadTransferable(type: Data.self), let j = UIImage(data: d)?.fittedJPEG(1400), j.count <= NNDeckInfo.maxAssetBytes else {
                        client.toast = "Không đọc được ảnh."; return
                    }
                    let a = client.storeAsset(j)
                    client.edit(id) { $0.background.asset = a; $0.background.style = .image }
                    photo = nil
                }
            }
        } else { ContentUnavailableView("Profile đã bị xoá", systemImage: "trash") }
    }
}
