import NNDeckKit
import SwiftUI

struct ConnectView: View {
    @Environment(DeckClient.self) private var client
    @State private var pairing: PairTarget?
    @State private var manual = false

    enum PairTarget: Identifiable {
        case found(DiscoveredMac), address(String, UInt16)
        var id: String { switch self { case .found(let m): m.id; case .address(let h, let p): "\(h):\(p)" } }
        var name: String { switch self { case .found(let m): m.name; case .address(let h, _): h } }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                VStack(spacing: 12) {
                    BrandMark(size: 54)
                    Text("NN Deck").font(.title.bold())
                    Text("Mở NN Deck trên Mac, chọn “Ghép thiết bị mới”, rồi chọn Mac ở dưới.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.padding(.top, 40)
                VStack(spacing: 10) {
                    if client.discovered.isEmpty {
                        HStack(spacing: 12) { ProgressView(); Text("Đang tìm Mac trong mạng Wi-Fi…").foregroundStyle(.secondary) }
                            .frame(maxWidth: .infinity, minHeight: 66).background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    ForEach(client.discovered) { m in
                        Button { pairing = .found(m) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "macstudio.fill").font(.title2).foregroundStyle(Theme.accent)
                                Text(m.name).font(.headline).foregroundStyle(.white)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 18).frame(minHeight: 66).background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }.buttonStyle(PressStyle()).accessibilityIdentifier("mac-row")
                    }
                }
                if client.browserDenied {
                    VStack(spacing: 8) {
                        Text("Có thể iPhone chưa cho phép NN Deck dùng Mạng cục bộ.").font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                        Button("Mở Cài đặt iPhone") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                    }
                }
                Button("Nhập địa chỉ IP") { manual = true }.accessibilityIdentifier("manual-ip")
            }
            .padding(.horizontal, 24).frame(maxWidth: 520).frame(maxWidth: .infinity)
        }
        .sheet(item: $pairing) { PINView(target: $0) }
        .sheet(isPresented: $manual) { AddressView { h, p in manual = false; Task { try? await Task.sleep(for: .milliseconds(400)); pairing = .address(h, p) } } }
    }
}

struct AddressView: View {
    var host = "", port = "\(NNDeckInfo.defaultPort)"
    let done: (String, UInt16) -> Void
    @State private var h = ""
    @State private var p = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.0.10", text: $h).keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never).accessibilityIdentifier("ip-host")
                    TextField("Cổng", text: $p).keyboardType(.numberPad).accessibilityIdentifier("ip-port")
                } footer: { Text("Xem địa chỉ IP và cổng trong NN Deck trên Mac, mục Tổng quan.") }
            }
            .navigationTitle("Địa chỉ của Mac").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tiếp") { done(h.trimmingCharacters(in: .whitespaces), UInt16(p)!) }.disabled(h.isEmpty || UInt16(p) == nil)
                }
            }
        }
        .onAppear { h = host; p = port }
        .presentationDetents([.medium])
    }
}

private struct PINView: View {
    let target: ConnectView.PairTarget
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 22) {
            Text("Nhập mã PIN").font(.title2.bold()).padding(.top, 30)
            Text("Mã 6 số đang hiện trong NN Deck trên \(target.name).").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            ZStack {
                TextField("", text: $pin).keyboardType(.numberPad).focused($focused).foregroundStyle(.clear).tint(.clear)
                    .accessibilityLabel("Mã PIN").accessibilityIdentifier("pin")
                HStack(spacing: 9) {
                    ForEach(0..<6, id: \.self) { i in
                        Text(i < pin.count ? String(Array(pin)[i]) : "").font(.system(size: 28, weight: .semibold, design: .rounded))
                            .frame(width: 44, height: 56).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(i == pin.count && focused ? Theme.accent : .clear, lineWidth: 2) }
                    }
                }.allowsHitTesting(false).accessibilityHidden(true)
            }.frame(height: 56)
            Group {
                if busy { ProgressView() } else if let error { Text(error).foregroundStyle(.orange).multilineTextAlignment(.center) } else { Text(" ") }
            }.font(.footnote).frame(minHeight: 40)
            Button("Huỷ") { dismiss() }
            Spacer()
        }
        .padding(.horizontal, 24)
        .onAppear { focused = true }
        .onChange(of: pin) { _, v in
            let digits = String(v.filter(\.isNumber).prefix(6))
            if digits != v { pin = digits; return }
            if digits.count == 6, !busy { submit() }
        }
        .presentationDetents([.medium, .large])
    }

    private func submit() {
        busy = true
        error = nil
        Task {
            do {
                switch target {
                case .found(let m): try await client.pair(with: m, pin: pin)
                case .address(let h, let p): try await client.pair(host: h, port: p, pin: pin)
                }
                dismiss()
            } catch {
                self.error = error.localizedDescription
                pin = ""
            }
            busy = false
        }
    }
}
