import SwiftUI

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var confirm: String?
    @State private var showSettings = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                if case .notPaired = model.state {
                    PairView()
                } else {
                    statusCard
                    if let s = model.status?.schedule, let at = s.pendingAt, at > 0 { pendingCard(s, at: at) }
                    if let last = model.lastChecked {
                        Text("Kiểm tra lúc \(last.formatted(date: .omitted, time: .shortened)) · tự kiểm tra mỗi 5 phút")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding()
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottom) {
            if let t = model.toast {
                Text("🐾 \(t)").font(.callout).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: model.toast)
        .sheet(isPresented: $showSettings) { SettingsView().environmentObject(model) }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button(confirmTitle, role: .destructive) { if let a = confirm { model.power(a) }; confirm = nil }
            Button("Huỷ", role: .cancel) { confirm = nil }
        }
    }

    private var confirmTitle: String {
        ["sleep": "Cho PC ngủ?", "shutdown": "Tắt PC?", "restart": "Khởi động lại PC?"][confirm ?? ""] ?? ""
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image("Mascot").resizable().scaledToFill().frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(model.config.paired ? model.config.pcName : "Stark Smart").font(.title2.bold())
                Text("Chào bạn 👋").font(.subheadline).foregroundStyle(Theme.accent)
            }
            Spacer()
            Button { showSettings = true } label: { Image(systemName: "gearshape.fill").font(.title3) }
                .buttonStyle(.borderless)
        }
        .padding(.top, 6)
    }

    @ViewBuilder private var statusCard: some View {
        Card {
            switch model.state {
            case .checking:
                HStack { ProgressView(); Text("Đang kiểm tra PC…") }
            case .on(_, let since):
                Label("Đang bật", systemImage: "checkmark.circle.fill").font(.title3.bold()).foregroundStyle(Theme.on)
                if since > 0 {
                    let secs = Int64(Date().timeIntervalSince1970) - since
                    Text("Bật được \(fmtDuration(max(0, secs)))").foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    powerButton("Ngủ", "moon.fill", "sleep")
                    powerButton("Tắt", "power", "shutdown")
                    powerButton("Khởi động lại", "arrow.clockwise", "restart")
                }
            case .starting:
                HStack { ProgressView(); Text("Đang khởi động…").font(.title3.bold()).foregroundStyle(Theme.starting) }
                Text("Windows thường mất 15–40 giây.").foregroundStyle(.secondary)
            case .off, .notPaired:
                Label("Đang tắt hoặc ngủ", systemImage: "moon.zzz.fill").font(.title3.bold()).foregroundStyle(Theme.off)
                Button { model.wake() } label: {
                    Label("Bật PC", systemImage: "power").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(Theme.on)
            }
            if let b = model.busy { Text(b).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func powerButton(_ title: String, _ icon: String, _ action: String) -> some View {
        Button { confirm = action } label: {
            VStack(spacing: 4) { Image(systemName: icon); Text(title).font(.caption) }.frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
        .disabled(model.busy != nil)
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
                Button("Hoãn 15'") { model.answerPending("snooze") }.buttonStyle(.bordered)
                Button(verb.capitalized + " ngay") { model.answerPending("now") }.buttonStyle(.bordered)
                Button("Giữ bật") { model.answerPending("cancel") }.buttonStyle(.bordered)
            }
        }
    }
}
