import AVFoundation
import NNDeckKit
import Photos
import PhotosUI
import SwiftUI

struct RestSettingsView: View {
    @Environment(DeckClient.self) private var client
    @Environment(\.openURL) private var openURL
    @AppStorage(RestScreen.Key.on) private var on = true
    @AppStorage(RestScreen.Key.after) private var after = 30
    @AppStorage(RestScreen.Key.slide) private var slide = 15
    @AppStorage(RestScreen.Key.shuffle) private var shuffle = true
    @AppStorage(RestScreen.Key.clock) private var clock = true
    @AppStorage(RestScreen.Key.level) private var level = 0.8
    @AppStorage(RestScreen.Key.camera) private var camera = false
    @AppStorage(RestScreen.Key.album) private var album = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var picking = false
    @State private var denied: String?
    private var photos: RestPhotos { .shared }

    var body: some View {
        Form {
            Section {
                Toggle("Bật màn hình nghỉ", isOn: $on).accessibilityIdentifier("rest-on")
                if on {
                    Picker("Nghỉ sau", selection: $after) { Text("30 giây").tag(30); ForEach([1, 2, 5, 10, 15, 30], id: \.self) { Text("\($0) phút").tag($0 * 60) } }
                    Button("Xem thử ngay", systemImage: "play.fill") { RestScreen.shared.begin() }.accessibilityIdentifier("rest-preview")
                }
            } footer: { Text("Khi NN Deck đang mở, màn hình không tự tắt. Không chạm trong khoảng thời gian này thì ảnh được trình chiếu. Đang nói chuyện với trợ lý hay xem màn hình Claude thì không nghỉ.") }

            Section {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(photos.files, id: \.self) { Thumb(url: $0) }
                        if photos.adding > 0 { ProgressView().frame(width: 84, height: 84) }
                    }.padding(.vertical, 4)
                }.scrollIndicators(.hidden).listRowInsets(.init(top: 4, leading: 16, bottom: 4, trailing: 0))
                    .frame(height: photos.files.isEmpty && photos.adding == 0 ? 0 : 96)
                Button("Thêm ảnh", systemImage: "plus") { picking = true }.accessibilityIdentifier("rest-add")
                Toggle("Dùng cả album Mục yêu thích của iPhone", isOn: .init(get: { album }, set: setAlbum))
            } header: { Text("Ảnh (\(photos.files.count))") } footer: { Text("Ảnh thêm vào được chép vào NN Deck và chỉ nằm trên iPhone này. Xoá ở đây không xoá ảnh gốc.") }

            Section("Trình chiếu") {
                Picker("Mỗi ảnh", selection: $slide) { ForEach([5, 10, 15, 30, 60], id: \.self) { Text($0 < 60 ? "\($0) giây" : "1 phút").tag($0) } }
                Toggle("Trộn thứ tự", isOn: $shuffle)
                Toggle("Hiện đồng hồ", isOn: $clock)
                LabeledContent("Độ sáng khi nghỉ") { Slider(value: $level, in: 0.2...1).frame(maxWidth: 170).accessibilityLabel("Độ sáng khi nghỉ") }
            }

            Section {
                Toggle("Nhận tay bằng camera trước", isOn: .init(get: { camera }, set: setCamera)).accessibilityIdentifier("rest-camera")
            } header: { Text("Đưa tay lại gần để thoát") } footer: {
                Text("Cảm biến gần luôn được dùng, nhưng chỉ nhận tay trong vài cm, thường chỉ khi máy dọc, và màn hình có thể tối đi trong tích tắc. Camera trước nhận từ xa hơn và cả khi máy ngang. Lúc nghỉ sẽ có chấm xanh báo camera đang bật và máy tốn pin hơn; hình không được lưu hay gửi đi. Chạm vào màn hình luôn thoát được.")
            }
        }
        .navigationTitle("Màn hình nghỉ").navigationBarTitleDisplayMode(.inline)
        .photosPicker(isPresented: $picking, selection: $picked, maxSelectionCount: 100, matching: .images)
        .staysAwake(picking) // bảng chọn ảnh do iOS vẽ, app không thấy các lần chạm trong đó
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task {
                let bad = await photos.add(items.map { i in { try? await i.loadTransferable(type: Data.self) } })
                if bad > 0 { client.toast = "\(bad) ảnh không đọc được nên chưa thêm." }
            }
        }
        .alert(denied ?? "", isPresented: .init(get: { denied != nil }, set: { if !$0 { denied = nil } })) {
            Button("Để sau", role: .cancel) {}
            Button("Mở Cài đặt iPhone") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
        }
        .onAppear { // quyền có thể đã bị tắt trong Cài đặt iPhone
            if camera, AVCaptureDevice.authorizationStatus(for: .video) != .authorized { camera = false }
            if album, !RestPhotos.albumAllowed { album = false }
        }
    }

    private func setCamera(_ v: Bool) {
        guard v else { camera = false; return }
        Task { if await AVCaptureDevice.requestAccess(for: .video) { camera = true } else { denied = "NN Deck chưa được dùng camera" } }
    }
    private func setAlbum(_ v: Bool) {
        guard v else { album = false; return }
        Task { _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite); if RestPhotos.albumAllowed { album = true } else { denied = "NN Deck chưa được xem ảnh" } }
    }
}

private struct Thumb: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        ZStack { Theme.surface; if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button { withAnimation { RestPhotos.shared.remove(url) } } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 20)).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6)).padding(5).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Bỏ ảnh này").accessibilityIdentifier("rest-remove")
            }
            .task { image = await Slide.file(url).load(260) }
    }
}
