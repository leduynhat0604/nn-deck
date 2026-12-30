import NNDeckKit
import SwiftUI

struct DictationView: View {
    /// Ứng dụng cần đưa ra trước khi gõ; nil là ứng dụng đang ở phía trước.
    var into: String? = nil
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("dictationLocale") private var locale = "vi-VN"
    @State private var dictation = Dictation()
    @FocusState private var typing: Bool

    @Environment(\.verticalSizeClass) private var height
    private var wide: Bool { height == .compact }
    private var trimmed: String { dictation.text.full.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            // Máy ngang: chữ bên trái, nút bên phải để bàn phím không che.
            let split = wide ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 14))
            split {
                if !wide { language }
                TextEditor(text: .init(get: { dictation.text.full }, set: { if !dictation.listening { dictation.text = DictationText($0) } }))
                    .font(.system(size: 20)).scrollContentBackground(.hidden).padding(10)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .focused($typing).accessibilityIdentifier("dictation-text")
                if wide { ScrollView { VStack(spacing: 12) { if typing { sending } else { language; tools } } }.scrollBounceBehavior(.basedOnSize).frame(width: 280) } else { tools }
            }
            .padding(wide ? 10 : 18)
            .navigationTitle(dictation.listening ? "Đang nghe…" : "Nói").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Huỷ") { dismiss() } } }
        }
        .presentationDetents([.medium, .large]).presentationBackground(Color(white: 0.09))
        .task(id: locale) { await dictation.start(locale: locale) }
        .onChange(of: typing) { _, on in if on { dictation.stop() } }
        .onChange(of: phase) { _, p in if p == .background { dictation.stop() } }
        .onDisappear { dictation.stop() }
    }

    private var language: some View {
        Picker("Ngôn ngữ", selection: $locale) { Text("Tiếng Việt").tag("vi-VN"); Text("日本語").tag("ja-JP"); Text("English").tag("en-US") }.pickerStyle(.segmented)
    }

    @ViewBuilder private var tools: some View {
        if dictation.listening {
            Label(dictation.onDevice ? "Nhận dạng ngay trên iPhone" : "Âm thanh được gửi tới Apple để nhận dạng", systemImage: dictation.onDevice ? "iphone" : "cloud")
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        if let e = dictation.error { Text(e).font(.footnote).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading) }
        HStack(spacing: 12) {
            Button { toggle() } label: {
                Label(dictation.listening ? "Dừng" : "Nói tiếp", systemImage: dictation.listening ? "stop.fill" : "mic.fill").frame(maxWidth: .infinity, minHeight: 34)
            }.buttonStyle(.bordered).tint(dictation.listening ? .red : Theme.accent).accessibilityIdentifier("dictation-toggle")
            Button { dictation.stop(); dictation.text = DictationText() } label: { Label("Xoá", systemImage: "trash").frame(minHeight: 34) }
                .buttonStyle(.bordered).disabled(trimmed.isEmpty)
        }
        sending
    }

    private var sending: some View {
        HStack(spacing: 12) {
            Button { send(false) } label: { Text("Gõ vào Mac").frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.bordered).accessibilityIdentifier("dictation-type")
            Button { send(true) } label: { Text("Gõ và gửi").bold().frame(maxWidth: .infinity, minHeight: 38) }.buttonStyle(.borderedProminent).accessibilityIdentifier("dictation-send")
        }.disabled(trimmed.isEmpty || !client.isOnline)
    }

    private func toggle() {
        if dictation.listening { dictation.stop() } else { typing = false; Task { await dictation.start(locale: locale) } }
    }

    private func send(_ andReturn: Bool) {
        let t = trimmed
        dictation.stop()
        if client.typeText(t, pressReturn: andReturn, into: into) { dismiss() }
    }
}
