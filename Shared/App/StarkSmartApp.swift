import SwiftUI

@main
struct StarkSmartApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    private var root: some View {
        HomeView()
            .environmentObject(model)
            .onAppear { model.start() }
            .onOpenURL { url in
                // starksmart://wake – from the iOS 16 widget
                if url.host == "wake" { model.wake() }
            }
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            root.frame(minWidth: 420, minHeight: 520)
        }
        .windowResizability(.contentSize)
        .onChange(of: phase) { p in
            if p == .active { model.start() }
        }
        MenuBarExtra {
            MenuBarContent().environmentObject(model)
        } label: {
            Image(systemName: menuIcon)
        }
        .menuBarExtraStyle(.window)
        #else
        WindowGroup { root }
            .onChange(of: phase) { p in
                if p == .active { model.start() } else if p == .background { model.stop() }
            }
        #endif
    }

    #if os(macOS)
    private var menuIcon: String {
        switch model.state {
        case .on: return "desktopcomputer"
        case .starting: return "hourglass"
        default: return "power"
        }
    }
    #endif
}

#if os(macOS)
/// The small panel under the menu bar icon.
struct MenuBarContent: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.config.paired ? model.config.pcName : "Stark Smart").font(.headline)
            switch model.state {
            case .on:
                Label("Đang bật", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.on)
                HStack {
                    Button("Ngủ") { model.power("sleep") }
                    Button("Tắt") { model.power("shutdown") }
                    Button("Khởi động lại") { model.power("restart") }
                }
            case .starting:
                Label("Đang khởi động…", systemImage: "hourglass").foregroundStyle(Theme.starting)
            case .checking:
                Label("Đang kiểm tra…", systemImage: "ellipsis")
            case .notPaired:
                Text("Mở cửa sổ Stark Smart để ghép nối.").font(.callout)
            case .off:
                Label("Đang tắt / ngủ", systemImage: "moon.zzz.fill").foregroundStyle(Theme.off)
                Button { model.wake() } label: { Label("Bật PC", systemImage: "power").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(Theme.on)
            }
            Divider()
            HStack {
                Button("Kiểm tra lại") { model.refresh() }
                Spacer()
                Button("Thoát") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { model.start() }
    }
}
#endif
