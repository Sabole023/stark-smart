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
                VStack(spacing: 22) {
                    if !model.occasion.greeting.isEmpty { greeting }
                    hero
                    if case .notPaired = model.state {
                        PairView()
                    } else {
                        actions
                        if let s = model.status?.schedule, let at = s.pendingAt, at > 0 { pendingCard(s, at: at) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 12)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) { footer }
            }
        }
        .tint(model.occasion.accent)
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
                    .background(.regularMaterial, in: Capsule())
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

    private var background: some View {
        LinearGradient(colors: [model.occasion.accent.opacity(0.22), .clear], startPoint: .top, endPoint: .center)
            .ignoresSafeArea()
    }

    private var greeting: some View {
        Text(model.occasion.greeting)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(model.occasion.accent.opacity(0.18), in: Capsule())
    }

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

    private var hero: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Image(model.occasion.imageName)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(width: 128, height: 128)
                    .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
                if model.config.paired {
                    Image(systemName: stateSymbol)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(stateColor, in: Circle())
                        .overlay(Circle().stroke(.background, lineWidth: 3))
                        .offset(x: 6, y: 6)
                }
            }
            VStack(spacing: 4) {
                Text(model.config.paired ? model.config.pcName : "Stark Smart")
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .lineLimit(1).minimumScaleFactor(0.6)
                statusLine
            }
        }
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
                Label(model.busy ?? "Bật máy", systemImage: "power")
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(Theme.on)
            .disabled(model.busy != nil)
            .keyboardShortcut(.defaultAction)
        case .starting:
            VStack(spacing: 10) {
                ProgressView().controlSize(.regular)
                Text("Windows thường lên sau 15–40 giây. App tự kiểm tra mỗi 3 giây.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.vertical, 8)
        case .on:
            HStack(spacing: 12) {
                tile("Ngủ", "moon.fill", .indigo, "sleep")
                tile("Khởi động lại", "arrow.clockwise", .orange, "restart")
                tile("Tắt máy", "power", .red, "shutdown")
            }
        case .notPaired:
            EmptyView()
        }
    }

    /// A Control Center–style square button.
    private func tile(_ title: String, _ icon: String, _ color: Color, _ action: String) -> some View {
        Button { confirm = action } label: {
            VStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(color.gradient, in: Circle())
                Text(title).font(.callout.weight(.medium)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.primary.opacity(0.06)))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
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
                .buttonStyle(.borderless)
                .disabled(model.isChecking || !model.config.paired)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.bar)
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
                Button("Hoãn 15 phút") { model.answerPending("snooze") }
                Button(verb.capitalized + " ngay") { model.answerPending("now") }
                Button("Giữ bật") { model.answerPending("cancel") }
            }
            .buttonStyle(.bordered)
        }
    }
}
