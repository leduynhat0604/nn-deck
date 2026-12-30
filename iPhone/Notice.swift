import NNDeckKit
import SwiftUI

/// Chỉ hiện khi có việc cần biết: mất kết nối, hoặc NN Deck trên Mac có bản mới. Máy ngang rút lại còn một nút.
struct Notice: View {
    let compact: Bool
    @Environment(DeckClient.self) private var client
    @State private var asking = false

    private var fresh: Bool { client.isOnline && client.macStatus.updateReady == true }
    private var offlineReason: String? { if case .offline(let why) = client.state { return why } else { return nil } }

    var body: some View {
        if let offlineReason {
            if compact { RailButton(icon: "wifi.exclamationmark", label: "Thử kết nối lại", tint: .orange) { client.toast = offlineReason; client.reconnect() }.accessibilityIdentifier("offline-reason") }
            else { offline(offlineReason) }
        } else if fresh {
            if compact {
                RailButton(icon: "arrow.down.circle.fill", label: "Khởi động lại sang bản mới", tint: .green) { asking = true }.accessibilityIdentifier("restart-agent")
                    .alert("Khởi động lại NN Deck trên Mac?", isPresented: $asking) {
                        Button("Để sau", role: .cancel) {}
                        Button("Khởi động lại") { client.restartAgent() }
                    } message: { Text("Bản mới đã nằm sẵn trên Mac. Chỉ ứng dụng NN Deck khởi động lại, không phải máy Mac.") }
            } else { update }
        }
    }

    private func offline(_ why: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
            Text(why).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.85)).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
            Button("Thử lại") { client.reconnect() }.font(.system(size: 13, weight: .semibold)).buttonStyle(.bordered)
        }
        .padding(.horizontal, 14).frame(minHeight: 52).background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 14).padding(.vertical, 4).accessibilityIdentifier("offline-reason")
    }

    private var update: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
            Text("NN Deck trên Mac có bản mới").font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
            Button("Khởi động lại") { client.restartAgent() }.font(.system(size: 13, weight: .semibold)).buttonStyle(.bordered).accessibilityIdentifier("restart-agent")
        }
        .padding(.horizontal, 14).frame(minHeight: 44).background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).padding(.horizontal, 14).padding(.vertical, 4)
    }
}

/// Nút của thanh bên phải khi máy ngang: chỉ có biểu tượng, không nền.
struct RailButton: View {
    let icon: String, label: String
    var tint = Color.white.opacity(0.75)
    let action: () -> Void
    var body: some View {
        Button { Haptics.press(); action() } label: {
            Image(systemName: icon).font(.system(size: 19, weight: .semibold)).foregroundStyle(tint).frame(width: DeckView.slim, height: 46).contentShape(Rectangle())
        }.buttonStyle(PressStyle()).accessibilityLabel(label)
    }
}
