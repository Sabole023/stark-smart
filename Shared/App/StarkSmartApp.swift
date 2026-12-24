import SwiftUI

@main
struct StarkSmartApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    @ViewBuilder private var root: some View {
        #if DEBUG
        if ProcessInfo.processInfo.environment["STARK_SHOT"] != nil {
            VouchersView().environmentObject(model).preferredColorScheme(model.appearance.scheme)
        } else { home }
        #else
        home
        #endif
    }

    private var home: some View {
        HomeView()
            .id(model.language)
            .environmentObject(model)
            .preferredColorScheme(model.appearance.scheme)
            .onAppear {
                Notifier.setup()
                model.start()
                #if os(macOS)
                Updater.shared.start()
                #endif
            }
            .onOpenURL { url in
                // starksmart://wake – from the iOS 16 widget
                if url.host == "wake" { model.wake() }
            }
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            root
                .frame(minWidth: 360, idealWidth: 380, minHeight: 640, idealHeight: 760)
                .navigationTitle("Stark Smart")
                .onAppear { DispatchQueue.main.async { model.applyPin() } }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 380, height: 760)
        .onChange(of: phase) { p in
            if p == .active { model.start() }
        }
        MenuBarExtra(isInserted: menuBarShown) {
            MenuBarContent().id(model.language).environmentObject(model)
                .preferredColorScheme(model.appearance.scheme)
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
    /// macOS writes this binding back on every scene update (same value). Writing a @Published property
    /// re-renders the scenes, which writes it again → endless loop (100% CPU on macOS 26). Only pass real changes.
    private var menuBarShown: Binding<Bool> {
        Binding(get: { model.showMenuBar }, set: { v in if v != model.showMenuBar { model.showMenuBar = v } })
    }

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
            HStack(spacing: 10) {
                Image("Logo").resizable().interpolation(.high).scaledToFit().frame(width: 34, height: 34)
                Text(model.config.paired ? model.config.pcName : "Stark Smart").font(.headline)
            }
            switch model.state {
            case .on:
                Label(L("Đang bật"), systemImage: "checkmark.circle.fill").foregroundStyle(Theme.on)
                HStack {
                    Button(L("Ngủ")) { model.power("sleep") }
                    Button(L("Tắt")) { model.power("shutdown") }
                    Button(L("Khởi động lại")) { model.power("restart") }
                }
            case .starting:
                Label(L("Đang khởi động…"), systemImage: "hourglass").foregroundStyle(Theme.starting)
            case .checking:
                Label(L("Đang kiểm tra…"), systemImage: "ellipsis")
            case .notPaired:
                Text(L("Mở cửa sổ Stark Smart để ghép nối.")).font(.callout)
            case .off:
                Label(L("Đang tắt / ngủ"), systemImage: "moon.zzz.fill").foregroundStyle(Theme.off)
                Button { model.wake() } label: { Label(L("Bật PC"), systemImage: "power").frame(maxWidth: .infinity) }
                    .glassButton(prominent: true)
            }
            Divider()
            HStack {
                Button(L("Làm mới")) { model.refreshNow() }
                Spacer()
                Button(L("Thoát")) { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 280)
        .onAppear { model.start() }
    }
}
#endif
