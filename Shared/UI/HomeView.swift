import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Main window, following the Stark Smart mockup: logo header, UpBro | AutoBro tabs (or the Cài đặt screen),
/// frosted panels, and a footer with Cài đặt + the light/dark switch.
struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var tab = 0            // 0 = UpBro, 1 = AutoBro
    @State private var inSettings = false

    var body: some View {
        content
            .onAppear { // after switching the language the window is rebuilt: stay on Cài đặt
                if model.languageJustChanged { model.languageJustChanged = false; inSettings = true }
            }
    }

    private var content: some View {
        VStack(spacing: 0) {
            topBar
            header
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            Group {
                if inSettings {
                    SettingsScreen(close: { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { inSettings = false } })
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    VStack(spacing: 12) {
                        #if os(macOS)
                        UpdateBanner().padding(.horizontal, 18)
                        #endif
                        if model.config.paired {
                            PillTabs(selection: $tab, items: [("UpBro", "desktopcomputer"), ("AutoBro", "calendar")])
                                .padding(.horizontal, 18)
                        }
                        ScrollView {
                            Group {
                                if tab == 1 && model.config.paired { AutoBroView() } else { UpBroScreen() }
                            }
                            .padding(.horizontal, 18)
                            .padding(.bottom, 12)
                        }
                    }
                    .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            footer
        }
        #if os(macOS)
        .ignoresSafeArea(.container, edges: .top)
        #endif
        .background(BrandBackground())
        .tint(Brand.action)
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text(t).font(.callout.weight(.medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassSurface(Capsule())
                    .padding(.bottom, 70).padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.toast)
        .background {
            Button("") { model.refreshNow() }.keyboardShortcut("r", modifiers: .command).hidden()
            Button("") { withAnimation { inSettings.toggle() } }.keyboardShortcut(",", modifiers: .command).hidden()
        }
    }

    // MARK: top bar (pin + close, next to the traffic lights)

    @ViewBuilder private var topBar: some View {
        #if os(macOS)
        HStack(spacing: 14) {
            Spacer()
            Button { model.pinned.toggle() } label: {
                Image(systemName: model.pinned ? "pin.fill" : "pin")
                    .rotationEffect(.degrees(model.pinned ? 0 : 45))
            }
            .help(model.pinned ? L("Bỏ ghim (cửa sổ không còn nằm trên cùng)") : L("Ghim cửa sổ luôn nằm trên cùng"))
            Button { NSApp.keyWindow?.performClose(nil) } label: { Image(systemName: "xmark") }
                .help(L("Đóng cửa sổ (app vẫn chạy trên thanh menu)"))
        }
        .buttonStyle(BubbleButtonStyle())
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 30)
        #else
        Color.clear.frame(height: 6)
        #endif
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("Logo")
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 74, height: 74)
                .shadow(color: Brand.violet.opacity(0.45), radius: 14, y: 6)
            VStack(alignment: .leading, spacing: 4) {
                Text("Stark Smart").font(.system(.title, design: .rounded).weight(.bold))
                Text(L("Luôn đồng hành cùng bạn")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { inSettings.toggle() }
            } label: {
                Label(inSettings ? L("Quay lại") : L("Cài đặt"), systemImage: inSettings ? "chevron.left" : "gearshape.fill")
                    .font(.callout.weight(.medium))
                    .padding(.vertical, 6).padding(.horizontal, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(BubbleButtonStyle(cornerRadius: 10))
            Divider().frame(height: 26)
            Spacer()
            ThemeSwitch(appearance: $model.appearance)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background {
            Rectangle().fill(.ultraThinMaterial).opacity(0.6)
                .overlay(alignment: .top) { Divider().opacity(0.5) }
        }
    }
}

// MARK: - UpBro

/// "Điều khiển PC" + "Trạng thái PC" panels (or pairing when not paired yet).
struct UpBroScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var confirm: String?

    var body: some View {
        VStack(spacing: 12) {
            if case .notPaired = model.state {
                PairView()
            } else {
                if let s = model.status?.schedule, let at = s.pendingAt, at > 0 { pendingCard(s, at: at) }
                controlCard
                statusCard
            }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible) {
            Button(confirmTitle, role: .destructive) { if let a = confirm { model.power(a) }; confirm = nil }
            Button(L("Huỷ"), role: .cancel) { confirm = nil }
        }
    }

    private var isOn: Bool { if case .on = model.state { return true }; return false }
    private var isStarting: Bool { if case .starting = model.state { return true }; return false }

    private var controlCard: some View {
        Card {
            PanelHeader(icon: "desktopcomputer", title: L("Điều khiển PC"))
            HStack(spacing: 10) {
                ControlButton(title: model.busy != nil && !isOn ? L("Đang bật…") : L("Bật"), icon: "power",
                              color: Theme.on, busy: isStarting || (model.busy != nil && !isOn),
                              enabled: !isOn && model.busy == nil) { model.wake() }
                ControlButton(title: L("Ngủ"), icon: "moon.fill", color: Brand.violet, enabled: isOn && model.busy == nil) { confirm = "sleep" }
                ControlButton(title: L("Tắt"), icon: "power", color: Color(red: 0.95, green: 0.38, blue: 0.52),
                              enabled: isOn && model.busy == nil) { confirm = "shutdown" }
                ControlButton(title: L("Khởi động lại"), icon: "arrow.clockwise", color: Brand.blue,
                              enabled: isOn && model.busy == nil) { confirm = "restart" }
            }
        }
    }

    private var statusCard: some View {
        Card {
            PanelHeader(icon: "info.circle", title: L("Trạng thái PC")) {
                Button { model.refreshNow() } label: {
                    Image(systemName: "arrow.clockwise")
                        .rotationEffect(.degrees(model.isChecking ? 360 : 0))
                        .animation(model.isChecking ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                                   value: model.isChecking)
                }
                .buttonStyle(BubbleButtonStyle())
                .foregroundStyle(.secondary)
                .help(L("Kiểm tra lại ngay (⌘R)"))
            }
            HStack(alignment: .center, spacing: 14) {
                MonitorArt(on: isOn, starting: isStarting)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        StatusDot(color: stateColor, pulsing: isOn || isStarting)
                        stateText.font(.callout.weight(.semibold)).foregroundStyle(stateColor)
                            .transaction { $0.animation = nil }
                    }
                    Label { uptimeText } icon: { Image(systemName: "clock") }
                    Label(connectionText, systemImage: "wifi")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            Divider().opacity(0.6)
            VStack(spacing: 8) {
                infoRow("macwindow", L("Phiên bản Windows"), model.status?.os ?? "—")
                infoRow("shippingbox", L("Phiên bản Stark (PC)"), model.status.map { "v\($0.version)" } ?? "—")
                infoRow("network", L("IP trong nhà"), model.status?.ip ?? (model.config.host.isEmpty ? "—" : model.config.host))
            }
        }
    }

    private func infoRow(_ icon: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Brand.periwinkle).frame(width: 20)
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.callout)
    }

    private var stateColor: Color {
        switch model.state {
        case .on: Theme.on
        case .starting: Theme.starting
        default: Theme.off
        }
    }

    @ViewBuilder private var stateText: some View {
        switch model.state {
        case .on: Text(L("PC đang bật"))
        case .starting(let at):
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(L("Đang khởi động · \(Int(ctx.date.timeIntervalSince(at)))s")).monospacedDigit()
            }
        case .checking: Text(L("Đang kiểm tra…"))
        default: Text(L("PC đang tắt / ngủ"))
        }
    }

    @ViewBuilder private var uptimeText: some View {
        if case .on(_, let since) = model.state, since > 0 {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                Text("Uptime: \(fmtDuration(max(0, Int64(ctx.date.timeIntervalSince1970) - since)))")
            }
        } else if let t = model.lastChecked {
            Text(L("Kiểm tra lúc \(Lang.date(t, .omitted, .shortened))"))
        } else {
            Text("Uptime: —")
        }
    }

    private var connectionText: String {
        if HomeAddr.ddnsWrong { return L("Tên miền (DDNS) đang trỏ sai IP nhà") }
        guard isOn else { return model.config.remoteHost != nil ? L("Từ xa: đã bật") : L("Kết nối: —") }
        if Net.Route.preferTunnel { return L("Kết nối: Qua WireGuard") }
        if Net.Route.preferRemote { return L("Kết nối: Qua internet") }
        return L("Kết nối: Trong mạng nhà")
    }

    private var confirmTitle: String {
        ["sleep": L("Cho PC ngủ?"), "shutdown": L("Tắt PC?"), "restart": L("Khởi động lại PC?")][confirm ?? ""] ?? ""
    }

    private func pendingCard(_ s: SchedStatus, at: Int64) -> some View {
        Card {
            let off = s.pendingAction == "shutdown"
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = max(0, at - Int64(ctx.date.timeIntervalSince1970))
                let time = String(format: "%d:%02d", left / 60, left % 60)
                Label(off ? L("PC sẽ tắt sau \(time)") : L("PC sẽ ngủ sau \(time)"), systemImage: "bed.double.fill")
                    .font(.headline).foregroundStyle(Theme.starting)
            }
            if let why = s.pendingWhy, !why.isEmpty { Text(Lang.raw(why)).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(L("Hoãn 15 phút")) { model.answerPending("snooze") }.glassButton()
                Button(off ? L("Tắt ngay") : L("Ngủ ngay")) { model.answerPending("now") }.glassButton()
                Button(L("Giữ bật")) { model.answerPending("cancel") }.glassButton(prominent: true)
            }
        }
    }
}

/// Square control from the mockup: frosted tile with a glowing icon, label underneath.
private struct ControlButton: View {
    let title: String
    let icon: String
    let color: Color
    var busy = false
    var enabled = true
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(enabled ? AnyShapeStyle(color.opacity(scheme == .dark ? 0.22 : 0.16)) : AnyShapeStyle(Color.primary.opacity(0.05)))
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(enabled ? color.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(enabled ? color : Color.secondary.opacity(0.6))
                            .shadow(color: enabled ? color.opacity(0.6) : .clear, radius: 8)
                    }
                }
                .frame(height: 60)
                Text(title)
                    .transaction { $0.animation = nil }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(enabled ? .primary : .secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(height: 30, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(BubbleButtonStyle(cornerRadius: 18))
        .disabled(!enabled)
    }
}

/// A small monitor drawing (lit screen when the PC is on).
private struct MonitorArt: View {
    let on: Bool
    let starting: Bool
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.09, blue: 0.20))
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(on || starting ? AnyShapeStyle(Brand.gradient) : AnyShapeStyle(Color(red: 0.13, green: 0.14, blue: 0.27)))
                    .padding(5)
                Image(systemName: on ? "macwindow.on.rectangle" : (starting ? "hourglass" : "moon.zzz.fill"))
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white.opacity(on || starting ? 0.95 : 0.45))
            }
            .frame(width: 96, height: 64)
            .shadow(color: on ? Brand.blue.opacity(0.5) : .clear, radius: 12, y: 4)
            Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 12, height: 8)
            Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 40, height: 4)
        }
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
            Circle().fill(color).frame(width: 9, height: 9)
        }
        .frame(width: 16, height: 16)
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) { big = true }
        }
    }
}
