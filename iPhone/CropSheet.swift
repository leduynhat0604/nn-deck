import SwiftUI
import UIKit

struct CropSource: Identifiable { let id = UUID(); let image: UIImage }

/// Kéo và chụm để chọn phần ảnh hiện trên phím, xem trước đúng hình phím.
struct CropSheet: View {
    let image: UIImage
    let done: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero

    var body: some View {
        NavigationStack {
            GeometryReader { g in
                let side = min(g.size.width - 40, g.size.height - 70, 340)
                let z = clampZoom(zoom * pinch), o = clamp(CGSize(width: offset.width + drag.width, height: offset.height + drag.height), z, side)
                VStack(spacing: 16) {
                    KeyCap(frame: CGSize(width: side, height: side)) { picture(z, o, side) }
                        .contentShape(Rectangle())
                        .gesture(DragGesture().updating($drag) { v, s, _ in s = v.translation }
                            .onEnded { v in offset = clamp(CGSize(width: offset.width + v.translation.width, height: offset.height + v.translation.height), clampZoom(zoom), side) }
                            .simultaneously(with: MagnifyGesture().updating($pinch) { v, s, _ in s = v.magnification }
                                .onEnded { v in zoom = clampZoom(zoom * v.magnification); offset = clamp(offset, zoom, side) }))
                        .accessibilityElement().accessibilityLabel("Ảnh trên phím").accessibilityIdentifier("crop")
                    Text("Kéo để dời ảnh, chụm hai ngón để phóng").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Dùng ảnh") { if let d = render(side) { done(d) }; dismiss() }.accessibilityIdentifier("crop-done")
                    }
                }
            }
            .navigationTitle("Căn ảnh").navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
        .preferredColorScheme(.dark)
    }

    private func fill(_ side: CGFloat) -> CGSize {
        let k = side / max(min(image.size.width, image.size.height), 1)
        return CGSize(width: image.size.width * k, height: image.size.height * k)
    }
    private func picture(_ z: CGFloat, _ o: CGSize, _ side: CGFloat) -> some View {
        let f = fill(side)
        return Color.black.overlay { Image(uiImage: image).resizable().frame(width: f.width * z, height: f.height * z).offset(o) }
    }
    private func clampZoom(_ z: CGFloat) -> CGFloat { min(max(z, 1), 6) }
    /// Không để hở mép phím.
    private func clamp(_ o: CGSize, _ z: CGFloat, _ side: CGFloat) -> CGSize {
        let f = fill(side), x = (f.width * z - side) / 2, y = (f.height * z - side) / 2
        return CGSize(width: min(max(o.width, -x), x), height: min(max(o.height, -y), y))
    }
    private func render(_ side: CGFloat) -> Data? {
        let out: CGFloat = 512, k = out / side, f = fill(side), z = clampZoom(zoom), o = clamp(offset, z, side)
        let w = f.width * z * k, h = f.height * z * k
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: fmt).image { _ in
            image.draw(in: CGRect(x: (out - w) / 2 + o.width * k, y: (out - h) / 2 + o.height * k, width: w, height: h))
        }.jpegData(compressionQuality: 0.88)
    }
}

extension UIImage {
    /// Có vùng trong suốt thật (logo PNG), không chỉ là có kênh alpha.
    var isCutout: Bool {
        guard hasTransparency, let cg = cgImage else { return false }
        let n = 32
        var px = [UInt8](repeating: 0, count: n * n * 4)
        px.withUnsafeMutableBytes { p in
            CGContext(data: p.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        return stride(from: 3, to: px.count, by: 4).filter { px[$0] < 128 }.count > n * n / 20
    }
    func fittedPNG(_ maxSide: CGFloat) -> Data? {
        let k = min(1, maxSide / max(size.width, size.height)), s = CGSize(width: size.width * k, height: size.height * k)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        return UIGraphicsImageRenderer(size: s, format: f).image { _ in draw(in: CGRect(origin: .zero, size: s)) }.pngData()
    }
}
