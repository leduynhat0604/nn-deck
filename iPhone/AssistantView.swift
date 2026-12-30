import NNDeckKit
import SwiftUI

/// Tab Trợ lý: giờ, thời tiết, tình trạng Mac, lưu lượng AI và màn hình Claude thu nhỏ.
struct AssistantView: View {
    @Environment(DeckClient.self) private var client
    @Environment(\.scenePhase) private var phase
    @State private var weather = Weather()
    @State private var showClaude = false
    @State private var oldMac = false
    private static let vi = Locale(identifier: "vi_VN")

    let talk: Conversation
    @AppStorage("brain") private var chosen = ""
    @State private var typing = ""
    @State private var keyboard: CGFloat = 0
    @FocusState private var typingFocus: Bool

    private var ready: [Brain] { client.brains.filter(\.ready).map(\.brain) }
    /// Claude thông minh hơn nên được dùng trước nếu Mac đã đăng nhập; không thì dùng mô hình chạy trên Mac.
    private var brain: Brain { Brain(rawValue: chosen).flatMap { ready.contains($0) ? $0 : nil } ?? (ready.contains(.claude) ? .claude : .local) }

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            if talk.isOn || !talk.turns.isEmpty { chat(wide) } else {
                if wide {
                    // Máy ngang: giờ và nút nói luôn ở bên trái, số liệu cuộn riêng bên phải.
                    HStack(spacing: 14) {
                        ScrollView { VStack(spacing: 10) { clock; hello(true) } }.scrollBounceBehavior(.basedOnSize)
                        ScrollView { VStack(spacing: 12) { claude; mac; usage } }
                    }.scrollIndicators(.hidden).padding(.trailing, 8)
                } else { ScrollView { VStack(spacing: 14) { clock; hello(false); claude; usage; mac }.padding(16) } }
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled { weather.refresh(); try? await Task.sleep(for: .seconds(60)) }
        }
        .task(id: client.isOnline && phase == .active) {
            guard client.isOnline, phase == .active else { return }
            client.requestBrains()
            if client.apps.isEmpty { client.requestApps() }
            let t = Date()
            while !Task.isCancelled {
                client.requestMacInfo()
                try? await Task.sleep(for: .seconds(3))
                oldMac = client.macInfo == nil && Date().timeIntervalSince(t) > 5
            }
        }
        .onAppear { talk.context = { context() } }
        .onChange(of: brain, initial: true) { _, b in talk.brain = b }
        .fullScreenCover(isPresented: $showClaude) { ClaudeScreenView().staysAwake() }
    }

    // MARK: Trò chuyện

    private var blocked: String? {
        if let m = missing { return m }
        if client.brains.isEmpty { return "Đang chuẩn bị trợ lý trên Mac…" }
        if ready.isEmpty { return client.brains.map(\.detail).joined(separator: " ") }
        return nil
    }

    private func hello(_ wide: Bool) -> some View {
        VStack(spacing: wide ? 7 : 14) {
            Button { begin() } label: { Orb(phase: .off).frame(width: wide ? 92 : 150, height: wide ? 92 : 150) }.buttonStyle(PressStyle()).disabled(blocked != nil).opacity(blocked == nil ? 1 : 0.4)
                .accessibilityLabel("Bắt đầu nói chuyện").accessibilityIdentifier("talk")
            Text(greeting).font(.system(size: 21, weight: .bold))
            Text(blocked ?? "Chạm rồi cứ nói bình thường. Mình trả lời xong sẽ tự nghe tiếp.").font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
            if let p = talk.problem { Text(p).font(.system(size: 13)).foregroundStyle(.orange).multilineTextAlignment(.center) }
            if client.brains.count > 1 {
                Menu {
                    ForEach(client.brains, id: \.brain) { b in
                        Button { chosen = b.brain.rawValue } label: { Label("\(b.brain.title)\(b.ready ? "" : " · " + b.detail)", systemImage: b.brain == brain ? "checkmark" : "circle") }.disabled(!b.ready)
                    }
                } label: { Label(brain.title, systemImage: "brain").font(.system(size: 12, weight: .semibold)) }
            }
        }.padding(.vertical, wide ? 0 : 10).frame(maxWidth: .infinity)
    }
    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) { case 4..<11: "Chào buổi sáng"; case 11..<14: "Chào buổi trưa"; case 14..<18: "Chào buổi chiều"; default: "Chào buổi tối" }
    }

    private func begin() { Haptics.press(); Task { await talk.start() } }

    private func chat(_ wide: Bool) -> some View {
        // Máy ngang: lời thoại và ô gõ bên trái, quả cầu và nút điều khiển bên phải.
        let split = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 10))
        return split {
            VStack(spacing: 10) {
            ScrollViewReader { p in
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(talk.turns) { bubble($0) }
                        if !talk.heard.isEmpty { bubble(.init(mine: true, text: talk.heard)).opacity(0.6) }
                        if let m = talk.problem { Text(m).font(.system(size: 13)).foregroundStyle(.orange) }
                        Color.clear.frame(height: 1).id("end")
                    }.padding(.horizontal, 16).padding(.top, 16)
                }
                .onChange(of: talk.turns) { withAnimation { p.scrollTo("end") } }
                .onChange(of: talk.heard) { p.scrollTo("end") }
            }
            if let a = talk.asking {
                VStack(spacing: 10) {
                    Text(a.title).font(.system(size: 16, weight: .bold))
                    HStack { Button("Không") { talk.answer(false) }.buttonStyle(.bordered); Button("Đồng ý") { talk.answer(true) }.buttonStyle(.borderedProminent).accessibilityIdentifier("agree") }
                }.padding(14).frame(maxWidth: .infinity).background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).padding(.horizontal, 16)
            }
            if wide, talk.isOn { field.padding(.horizontal, 16) }
            }
            VStack(spacing: 10) {
                Button { if talk.isOn { talk.tapped() } else { begin() } } label: { Orb(phase: talk.phase).frame(width: wide ? 76 : 96, height: wide ? 76 : 96) }.buttonStyle(PressStyle()).accessibilityLabel(status)
                Text(status).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center).accessibilityIdentifier("talk-status")
                HStack(spacing: 10) {
                    if talk.isOn {
                        if !wide { field }
                        if talk.speaks { round(talk.muted ? "mic.slash.fill" : "mic.fill", talk.muted ? "Bật mic" : "Tắt mic") { talk.toggleMute() } }
                        round("xmark", "Kết thúc", .red) { talk.stop() }
                    } else {
                        Button("Về trang trợ lý") { talk.clear() }.buttonStyle(.bordered).accessibilityIdentifier("talk-home")
                    }
                }.padding(.horizontal, wide ? 0 : 16).padding(.bottom, wide ? 0 : 6)
            }.frame(width: wide ? 170 : nil)
        }
        // DeckView bỏ qua vùng bàn phím, nên chỗ này tự nhường chỗ (trừ thanh tab đã nằm dưới).
        .padding(.bottom, max(0, keyboard - (wide ? DeckView.edge : 84)))
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            guard let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            withAnimation(.easeOut(duration: 0.25)) { keyboard = max(0, UIScreen.main.bounds.height - f.minY) }
        }
    }
    private var field: some View {
        TextField("Hoặc gõ ở đây", text: $typing).focused($typingFocus).padding(11).background(Theme.surface, in: Capsule()).submitLabel(.send)
            .onSubmit { talk.say(typing); typing = "" }.accessibilityIdentifier("talk-text")
    }
    private var status: String {
        if talk.muted { return "Mic đang tắt" }
        return switch talk.phase {
        case .off: "Mic đã tắt. Chạm để nói tiếp"
        case .starting: "Đang mở mic…"
        case .listening: talk.speaks ? "Mic đang bật, mình đang nghe" : "Gõ để trò chuyện"
        case .thinking: "Đang nghĩ…"
        case .speaking: "Đang nói. Cứ nói chen vào nếu muốn"
        }
    }
    private func round(_ icon: String, _ label: String, _ c: Color = .white, _ act: @escaping () -> Void) -> some View {
        Button { Haptics.press(); act() } label: { Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(c).frame(width: 44, height: 44).background(Theme.surface, in: Circle()) }.accessibilityLabel(label)
    }
    private func bubble(_ t: Conversation.Turn) -> some View {
        HStack {
            if t.mine { Spacer(minLength: 50) }
            if t.note { Label(t.text, systemImage: "bolt.fill").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.6)) }
            else { Text(t.text).font(.system(size: 17)).padding(.horizontal, 14).padding(.vertical, 10).background(t.mine ? AnyShapeStyle(Theme.accent.opacity(0.55)) : AnyShapeStyle(Theme.surface), in: RoundedRectangle(cornerRadius: 18, style: .continuous)) }
            if !t.mine { Spacer(minLength: 30) }
        }.accessibilityElement(children: .combine).accessibilityIdentifier(t.mine ? "said" : t.note ? "did" : "replied")
    }

    /// Những gì trợ lý được biết tại lúc hỏi. Chỉ có số liệu thật đang hiện trên màn hình.
    private func context() -> String {
        var l = ["Bây giờ là " + Date().formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute().locale(Self.vi))]
        if let w = weather.now { l.append("Thời tiết ngoài trời\(weather.place.map { " ở " + $0 } ?? ""): \(Int(w.temperature.rounded())) độ, cảm giác như \(Int(w.feels.rounded())) độ, \(Weather.look(w.code, day: w.day).0.lowercased())\(w.high.map { ", cao nhất \(Int($0.rounded())) độ" } ?? "")\(w.low.map { ", thấp nhất \(Int($0.rounded())) độ" } ?? "")") }
        else { l.append("Thời tiết: chưa có số liệu") }
        if let i = client.macInfo {
            l.append("Mac: CPU \(Int(i.cpuPercent ?? 0))%, bộ nhớ \(Int(i.memoryPercent ?? 0))%\(i.chipTemperature.map { ", chip \(Int($0)) độ" } ?? "")")
            let now = Date().timeIntervalSince1970
            for s in ["Claude", "Codex"] where !i.usage.contains(where: { $0.service == s && !$0.isExpired(now: now) }) { l.append("Lưu lượng \(s): chưa có số mới") }
            l.append("Lưu lượng chat của ChatGPT: không có số liệu")
            for u in i.usage where !u.isExpired(now: now) { l.append("Lưu lượng \(u.service) chu kỳ \(u.windowMinutes / 60) giờ: còn \(Int(100 - u.usedPercent))%, đo lúc \(day(u.measuredAt))") }
        }
        if let f = client.apps.first(where: { client.isFront($0) }) { l.append("Ứng dụng phía trước: \(f.name)") }
        l.append("Đang mở: " + client.runningApps.map(\.name).joined(separator: ", "))
        l.append("Ứng dụng hay dùng: " + client.frequentApps.prefix(25).map(\.name).joined(separator: ", "))
        if let p = client.config.profile(client.view.profileID) { l.append("Nút trên deck \(p.name): " + p.allButtons.map(\.title).joined(separator: ", ")) }
        return l.joined(separator: "\n")
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12, content: c).padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
    private func title(_ s: String) -> some View { Text(s).font(.system(size: 15, weight: .bold)).accessibilityAddTraits(.isHeader) }

    // MARK: Giờ và thời tiết

    private var clock: some View {
        card {
            HStack(alignment: .top) {
                TimelineView(.everyMinute) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute()).font(.system(size: 56, weight: .semibold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                        Text(c.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Self.vi))).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7))
                    }
                }.accessibilityIdentifier("assistant-clock")
                Spacer(minLength: 8)
                if let w = weather.now {
                    let look = Weather.look(w.code, day: w.day)
                    VStack(alignment: .trailing, spacing: 3) {
                        HStack(spacing: 6) { Image(systemName: look.1).symbolRenderingMode(.multicolor); Text("\(Int(w.temperature.rounded()))°") }.font(.system(size: 34, weight: .semibold, design: .rounded))
                        Text(look.0).font(.system(size: 13, weight: .medium))
                        if let h = w.high, let l = w.low { Text("Cao \(Int(h.rounded()))° · Thấp \(Int(l.rounded()))°").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
                        if let p = weather.place { Text(p).font(.system(size: 12)).foregroundStyle(.white.opacity(0.7)) }
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("assistant-weather")
                } else if weather.needsPermission {
                    Button { weather.allow() } label: { Label("Bật thời tiết", systemImage: "location.fill").font(.system(size: 13, weight: .semibold)) }.buttonStyle(.bordered).accessibilityIdentifier("weather-allow")
                } else if weather.problem == nil { ProgressView() }
            }
            if weather.now == nil, let p = weather.problem { Text(p).font(.system(size: 12.5)).foregroundStyle(.orange) }
            if weather.now != nil { Link("Dữ liệu: Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)) }
        }
    }

    // MARK: Claude

    private var claude: some View {
        Button { Haptics.press(); showClaude = true } label: {
            card {
                HStack(spacing: 14) {
                    Image(systemName: "macwindow").font(.system(size: 26, weight: .medium)).foregroundStyle(Theme.accent).frame(width: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Mở màn hình Claude").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                        Text("Xem Claude trên Mac đang làm gì, chạm để điều khiển và nói với nó").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.4))
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).disabled(!client.isOnline || oldMac).opacity(client.isOnline && !oldMac ? 1 : 0.45).accessibilityIdentifier("open-claude")
    }

    // MARK: Lưu lượng

    private var missing: String? {
        if !client.isOnline { return "Chưa kết nối Mac." }
        if oldMac { return "Hãy thoát NN Deck trên Mac rồi mở lại để dùng bản mới." }
        return nil
    }

    private var usage: some View {
        card {
            title("Lưu lượng còn lại")
            if let missing { note(missing) } else if let i = client.macInfo {
                let now = Date().timeIntervalSince1970
                ForEach(["Claude", "Codex"], id: \.self) { s in
                    let list = i.usage.filter { $0.service == s }
                    if list.isEmpty { note("\(s == "Codex" ? "Codex (GPT)" : s): chưa có số liệu trên Mac.") }
                    ForEach(list) { limit($0, now) }
                }
                note("ChatGPT không ghi lưu lượng trò chuyện trên Mac nên chưa hiện được.")
            } else { ProgressView() }
        }.accessibilityIdentifier("assistant-usage")
    }

    private func limit(_ u: UsageLimit, _ now: Double) -> some View {
        let left = max(0, min(100, 100 - u.usedPercent)), old = u.isExpired(now: now)
        // Claude chỉ thỉnh thoảng ghi số này và nó đổi theo mọi thiết bị, nên quá một giờ thì không coi là số hiện tại.
        let stale = !old && u.resetsAt == nil && now - u.measuredAt > 3600, dim = old || stale
        let span = switch u.windowMinutes { case 300: "5 giờ"; case 10080: "tuần"; case 40000...46000: "tháng"; default: "\(u.windowMinutes / 60) giờ" }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("\(u.service == "Codex" ? "Codex (GPT)" : u.service) · \(span)").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(old ? "Chưa có số mới" : stale ? "Số cũ: \(Int(left.rounded()))%" : "Còn \(Int(left.rounded()))%").font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(dim ? .white.opacity(0.5) : left < 15 ? .orange : .white)
            }
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.12)).overlay(alignment: .leading) { if !old { Capsule().fill(stale ? Color.white.opacity(0.3) : left < 15 ? Color.orange : Theme.accent).frame(width: g.size.width * left / 100) } }
            }.frame(height: 6)
            HStack {
                Text("Ghi lúc \(day(u.measuredAt))")
                Spacer()
                if let r = u.resetsAt, !old { Text("Làm mới \(day(r))") }
            }.font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        }.accessibilityElement(children: .combine)
    }
    private func day(_ t: Double) -> String {
        let d = Date(timeIntervalSince1970: t), hm = d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        return Calendar.current.isDateInToday(d) ? hm : hm + " " + d.formatted(.dateTime.day().month(.defaultDigits).locale(Self.vi))
    }
    private func note(_ s: String) -> some View { Text(s).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.65)) }

    // MARK: Mac

    private var mac: some View {
        card {
            title(client.mac?.name ?? "Mac")
            if let missing { note(missing) } else if let i = client.macInfo {
                HStack { stat("CPU", i.cpuPercent.map { "\(Int($0.rounded()))%" }); stat("Bộ nhớ", i.memoryPercent.map { "\(Int($0.rounded()))%" }); stat("Nhiệt độ chip", i.chipTemperature.map { "\(Int($0.rounded()))°C" }) }
            } else { ProgressView() }
        }.accessibilityIdentifier("assistant-mac")
    }
    private func stat(_ t: String, _ v: String?) -> some View {
        VStack(spacing: 3) { Text(v ?? "—").font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit(); Text(t).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.65)) }
            .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

/// Quả cầu trợ lý: màu và nhịp cho biết đang nghe, nghĩ hay nói.
struct Orb: View {
    let phase: Conversation.Phase
    @Environment(\.accessibilityReduceMotion) private var still
    private var colors: [Color] {
        switch phase {
        case .listening: [.green, .teal, .cyan]
        case .thinking, .starting: [.orange, .pink, .purple]
        case .speaking: [.cyan, .blue, .purple]
        case .off: [Theme.accent, .purple, .cyan]
        }
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || phase == .off)) { c in
            let t = c.date.timeIntervalSinceReferenceDate, speed = phase == .speaking ? 5.0 : phase == .thinking ? 3.2 : 1.8
            let beat = still || phase == .off ? 0 : sin(t * speed) * (phase == .speaking ? 0.07 : 0.035)
            ZStack {
                Circle().fill(RadialGradient(colors: [colors[0].opacity(0.45), .clear], center: .center, startRadius: 10, endRadius: 90)).scaleEffect(1.25 + beat * 2)
                Circle().fill(AngularGradient(colors: colors + [colors[0]], center: .center, angle: .radians(still || phase == .off ? 0 : t * speed / 3))).blur(radius: 9).clipShape(Circle())
                Circle().fill(RadialGradient(colors: [.white.opacity(0.55), .clear], center: .init(x: 0.35, y: 0.28), startRadius: 0, endRadius: 46))
                Image(systemName: phase == .listening ? "waveform" : phase == .off ? "mic.fill" : "sparkles").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
            }.scaleEffect(0.86 + beat)
        }
    }
}

/// Cửa sổ Claude trên Mac, truyền trực tiếp. Chạm là bấm, vuốt là cuộn, chụm để phóng to.
struct ClaudeScreenView: View {
    static let app = "com.anthropic.claudefordesktop"
    @Environment(DeckClient.self) private var client
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage("claudeFit") private var fit = true
    @State private var speaking = false
    @State private var zoom: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var anchor = UnitPoint.center
    @State private var lastY: CGFloat?
    @State private var dot: CGPoint?

    @Environment(\.verticalSizeClass) private var height
    private var wide: Bool { height == .compact }
    private var live: Bool { client.isOnline && phase == .active }

    var body: some View {
        let split = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        split {
            if wide {
                VStack(spacing: 14) { close; Spacer(); reset }.frame(width: DeckView.rail).padding(.vertical, DeckView.edge)
            } else {
                HStack(spacing: 10) { close; Text("Claude trên Mac").font(.headline); Spacer(); reset; shape }.padding(.horizontal, 14).padding(.top, 10)
            }
            screen.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, wide ? DeckView.edge : 0)
            if wide {
                VStack(spacing: 14) {
                    escape; Spacer()
                    Button { Haptics.press(); speaking = true } label: { Image(systemName: "mic.fill").font(.system(size: 20, weight: .semibold)).frame(width: 56, height: 76) }
                        .buttonStyle(.plain).background(Theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous)).disabled(!client.isOnline).accessibilityLabel("Nói hoặc gõ cho Claude").accessibilityIdentifier("claude-speak")
                }.frame(width: DeckView.rail).padding(.vertical, DeckView.edge)
            } else {
                HStack(spacing: 10) {
                    escape
                    Button { Haptics.press(); speaking = true } label: { Label("Nói hoặc gõ cho Claude", systemImage: "mic.fill").frame(maxWidth: .infinity, minHeight: 40) }
                        .buttonStyle(.borderedProminent).disabled(!client.isOnline).accessibilityIdentifier("claude-speak")
                }.padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
        .ignoresSafeArea(.container, edges: wide ? .bottom : [])
        .background(Color.black.ignoresSafeArea()).preferredColorScheme(.dark).statusBarHidden()
        .sheet(isPresented: $speaking) { DictationView(into: Self.app) }
        .onChange(of: live, initial: true) { _, on in if on { client.screen(.start(fit: portrait)) } }
        .onChange(of: portrait) { client.screen(.start(fit: portrait)) }
        .onDisappear { client.screen(.stop) }
    }

    /// Máy ngang thì để cửa sổ Claude theo khổ gốc của nó, vốn đã rộng.
    private var portrait: Bool { fit && !wide }
    private var close: some View {
        Button { dismiss() } label: { Image(systemName: "chevron.down").frame(width: 44, height: 40) }.accessibilityLabel("Đóng").accessibilityIdentifier("claude-close")
    }
    @ViewBuilder private var reset: some View { if zoom > 1 { Button("Thu lại") { zoom = 1 }.font(.footnote.bold()) } }
    private var shape: some View {
        Toggle(isOn: $fit) { Image(systemName: "rectangle.portrait") }.toggleStyle(.button).accessibilityLabel("Thu cửa sổ Claude về khổ dọc")
    }
    private var escape: some View { Button { client.screen(.escape) } label: { Text("Esc").frame(width: wide ? 34 : 48, height: 40) }.buttonStyle(.bordered) }

    @ViewBuilder private var screen: some View {
        if !client.isOnline {
            ContentUnavailableView("Mất kết nối Mac", systemImage: "wifi.slash", description: Text("Hình sẽ hiện lại khi nối được."))
        } else if let why = client.screenProblem {
            VStack(spacing: 14) {
                ContentUnavailableView("Chưa xem được Claude", systemImage: "rectangle.dashed", description: Text(why)).fixedSize(horizontal: false, vertical: true)
                Button("Thử lại") { client.screen(.start(fit: portrait)) }.buttonStyle(.bordered)
            }.accessibilityIdentifier("claude-problem")
        } else if let d = client.screenFrame, let img = UIImage(data: d) {
            GeometryReader { g in
                let k = min(g.size.width / img.size.width, g.size.height / img.size.height), w = img.size.width * k, h = img.size.height * k
                Image(uiImage: img).resizable().interpolation(.high).frame(width: w, height: h)
                    .overlay { if let dot { Circle().fill(Theme.accent.opacity(0.5)).frame(width: 26, height: 26).position(dot).allowsHitTesting(false) } }
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { t in
                        Haptics.press()
                        client.screen(.tap(x: t.location.x / w, y: t.location.y / h))
                        dot = t.location
                        Task { try? await Task.sleep(for: .milliseconds(250)); dot = nil }
                    })
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { v in
                        let y = v.translation.height, dy = y - (lastY ?? 0)
                        guard pinch == 1, abs(dy) >= 4 else { return }
                        lastY = y
                        client.screen(.scroll(x: min(1, max(0, v.startLocation.x / w)), y: min(1, max(0, v.startLocation.y / h)), dy: dy * 2.5))
                    }.onEnded { _ in lastY = nil })
                    .simultaneousGesture(MagnifyGesture().onChanged { if zoom == 1 { anchor = $0.startAnchor }; pinch = $0.magnification }.onEnded { zoom = min(4, max(1, zoom * $0.magnification)); pinch = 1 })
                    .scaleEffect(max(1, zoom * pinch), anchor: anchor)
                    .frame(width: g.size.width, height: g.size.height)
            }.clipped().accessibilityElement().accessibilityLabel("Màn hình Claude").accessibilityIdentifier("claude-frame")
        } else { ProgressView("Đang mở màn hình Claude…") }
    }
}
