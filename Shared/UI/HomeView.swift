import SwiftUI

/// Main window: one clear status, one obvious action – in the spirit of Apple's own utilities.
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirm: String?
    @State private var showSettings = false
    @State private var tab = 0  // 0 = PC, 1 = AutoBro

    var body: some View {
        ZStack {
            background
            if tab == 1 && model.config.paired {
                AutoBroView()
            } else {
            ScrollView {
                VStack(spacing: 14) {
                    header
                    if case .notPaired = model.state {
                        PairView()
                    } else {
                        if let s = model.status?.schedule, let at = s.pendingAt, at > 0 { pendingCard(s, at: at) }
                        actions
                        infoGrid
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) { footer }
            }
        }
        .tint(Theme.accent)
        .toolbar {
            if model.config.paired {
                ToolbarItem(placement: .principal) {
                    Picker("", selection: $tab) {
                        Text("Máy tính").tag(0)
                        Text("AutoBro").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.refreshNow() } label: {
                    Label("Làm mới", systemImage: "arrow.clockwise")
                        .rotationEffect(.degrees(model.isChecking ? 360 : 0))
                        .animation(model.isChecking ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                                   value: model.isChecking)
                }
                .help("Kiểm tra lại ngay (⌘R)")
                .keyboardShortcut("r", modifiers: .command)
                Button { showSettings = true } label: { Label("Cài đặt", systemImage: "gearshape") }
                    .help("Cài đặt (⌘,)")
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t).font(.callout.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                    .glassSurface(Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    .padding(.bottom, 56)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.toast)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: stateKey)
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(model) }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible) {
            Button(confirmTitle, role: .destructive) { if let a = confirm { model.power(a) }; confirm = nil }
            Button("Huỷ", role: .cancel) { confirm = nil }
        }
    }

    // MARK: pieces

    private var stateKey: Int {
        switch model.state { case .notPaired: 0; case .checking: 1; case .on: 2; case .off: 3; case .starting: 4 }
    }

    private var background: some View { BrandBackground() }

    private var stateColor: Color {
        switch model.state {
        case .on: Theme.on
        case .starting: Theme.starting
        case .checking: .secondary
        default: Theme.off
        }
    }

    private var stateSymbol: String {
        switch model.state {
        case .on: "checkmark"
        case .starting: "hourglass"
        case .checking: "ellipsis"
        default: "moon.zzz.fill"
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("Logo")
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 62, height: 62)
                .shadow(color: Brand.violet.opacity(0.45), radius: 12, y: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.config.paired ? model.config.pcName : "Stark Smart")
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .lineLimit(1).minimumScaleFactor(0.7)
                HStack(spacing: 7) {
                    if model.config.paired { StatusDot(color: stateColor, pulsing: isLive) }
                    statusLine.font(.callout)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var isLive: Bool {
        switch model.state { case .on, .starting: true; default: false }
    }

    private var isStarting: Bool { if case .starting = model.state { return true }; return false }

    @ViewBuilder private var statusLine: some View {
        switch model.state {
        case .notPaired:
            Text("Chưa ghép nối với PC").foregroundStyle(.secondary)
        case .checking:
            Text("Đang kiểm tra…").foregroundStyle(.secondary)
        case .on(_, let since):
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                let secs = since > 0 ? max(0, Int64(ctx.date.timeIntervalSince1970) - since) : 0
                Text(since > 0 ? "Đang bật · \(fmtDuration(secs))" : "Đang bật")
                    .foregroundStyle(Theme.on).fontWeight(.medium)
            }
        case .starting(let at):
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("Đang khởi động · \(Int(ctx.date.timeIntervalSince(at))) giây")
                    .foregroundStyle(Theme.starting).fontWeight(.medium).monospacedDigit()
            }
        case .off:
            Text("Đã tắt hoặc đang ngủ").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        switch model.state {
        case .off, .checking:
            Button { model.wake() } label: {
                VStack(spacing: 12) {
                    PowerDrop(busy: model.busy != nil)
                    Text(model.busy ?? "Bật máy").font(.headline)
                        .foregroundStyle(.primary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(BubbleButtonStyle(ring: true))
            .disabled(model.busy != nil)
            .keyboardShortcut(.defaultAction)
            .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
        case .starting:
            HStack(spacing: 14) {
                ProgressView().controlSize(.regular)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Đang khởi động Windows").font(.headline)
                    Text("Thường mất 15–40 giây, app tự kiểm tra mỗi 3 giây.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
        case .on:
            HStack(spacing: 10) {
                tile("Ngủ", "moon.fill", Brand.indigo, "sleep")
                tile("Khởi động lại", "arrow.clockwise", Brand.blue, "restart")
                tile("Tắt máy", "power", Color(red: 0.93, green: 0.36, blue: 0.55), "shutdown")
            }
        case .notPaired:
            EmptyView()
        }
    }

    /// Four small facts so the window is useful at a glance instead of empty.
    private var infoGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: cols, spacing: 10) {
            if case .on(_, let since) = model.state {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    InfoTile(icon: "clock.fill", title: "Đã bật",
                             value: since > 0 ? fmtDuration(max(0, Int64(ctx.date.timeIntervalSince1970) - since)) : "—")
                }
            } else {
                InfoTile(icon: "clock.fill", title: "Kiểm tra lúc",
                         value: model.lastChecked.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—")
            }
            InfoTile(icon: "tag.fill", title: "AutoBro", value: nextHunt)
            InfoTile(icon: "network", title: "IP trong nhà", value: model.status?.ip ?? (model.config.host.isEmpty ? "—" : model.config.host))
            InfoTile(icon: "globe", title: "Từ xa",
                     value: model.config.remoteHost != nil ? "Đã bật" : (model.config.wakeHost.isEmpty ? "Chỉ trong nhà" : "Chỉ bật máy"))
        }
    }

    private var nextHunt: String {
        guard model.auto.enabled else { return "Đang tắt" }
        guard let e = model.upcoming.first else { return "Chưa có lịch" }
        let cal = Calendar.current
        let day = cal.isDateInToday(e.date) ? "hôm nay" : (cal.isDateInTomorrow(e.date) ? "mai" : e.date.formatted(.dateTime.day().month(.twoDigits)))
        return "\(e.date.addingTimeInterval(10 * 60).formatted(date: .omitted, time: .shortened)) \(day)"
    }

    /// A Control Center–style square button with the water-bubble press.
    private func tile(_ title: String, _ icon: String, _ color: Color, _ action: String) -> some View {
        Button { confirm = action } label: {
            VStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(color.gradient, in: Circle())
                    .overlay(Circle().fill(LinearGradient(colors: [.white.opacity(0.45), .clear], startPoint: .top, endPoint: .center)).padding(2))
                    .shadow(color: color.opacity(0.45), radius: 8, y: 4)
                Text(title).font(.callout.weight(.medium)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .glassSurface(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(BubbleButtonStyle(cornerRadius: 22))
        .disabled(model.busy != nil)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if model.isChecking {
                ProgressView().controlSize(.small)
                Text("Đang kiểm tra…")
            } else if let last = model.lastChecked {
                Text("Cập nhật lúc \(last.formatted(date: .omitted, time: .standard))")
            }
            Spacer()
            Button("Làm mới") { model.refreshNow() }
                .buttonStyle(BubbleButtonStyle())
                .disabled(model.isChecking || !model.config.paired)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20).padding(.vertical, 8)
    }

    private var confirmTitle: String {
        ["sleep": "Cho PC ngủ?", "shutdown": "Tắt PC?", "restart": "Khởi động lại PC?"][confirm ?? ""] ?? ""
    }

    private func pendingCard(_ s: SchedStatus, at: Int64) -> some View {
        Card {
            let verb = s.pendingAction == "shutdown" ? "tắt" : "ngủ"
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = max(0, at - Int64(ctx.date.timeIntervalSince1970))
                Label(String(format: "PC sẽ \(verb) sau %d:%02d", left / 60, left % 60), systemImage: "bed.double.fill")
                    .font(.headline).foregroundStyle(Theme.starting)
            }
            if let why = s.pendingWhy, !why.isEmpty { Text(why).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Hoãn 15 phút") { model.answerPending("snooze") }.glassButton()
                Button(verb.capitalized + " ngay") { model.answerPending("now") }.glassButton()
                Button("Giữ bật") { model.answerPending("cancel") }.glassButton(prominent: true)
            }
        }
    }
}

/// The big power button: a glossy water drop in the logo's colours.
private struct PowerDrop: View {
    let busy: Bool
    var body: some View {
        ZStack {
            Circle().fill(Brand.gradient)
            Circle().fill(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0)], startPoint: .top, endPoint: .center))
                .padding(5)
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1)
            if busy {
                ProgressView().controlSize(.large).tint(.white)
            } else {
                Image(systemName: "power").font(.system(size: 40, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .frame(width: 112, height: 112)
        .shadow(color: Brand.violet.opacity(0.5), radius: 22, y: 10)
    }
}

/// Small glass fact card: icon, title, value.
struct InfoTile: View {
    let icon: String
    let title: String
    let value: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Brand.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassSurface(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Status light; breathes while the PC is on or starting.
struct StatusDot: View {
    let color: Color
    let pulsing: Bool
    @State private var big = false
    var body: some View {
        ZStack {
            if pulsing {
                Circle().fill(color.opacity(0.35)).frame(width: 16, height: 16)
                    .scaleEffect(big ? 1 : 0.5).opacity(big ? 0 : 1)
            }
            Circle().fill(color).frame(width: 8, height: 8)
        }
        .frame(width: 16, height: 16)
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { big = true }
        }
    }
}
