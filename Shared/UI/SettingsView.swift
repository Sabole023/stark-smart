import SwiftUI
#if os(macOS)
import ServiceManagement
#endif

/// Cài đặt chung: PC connection, waking, remote access, appearance, unpairing.
struct GeneralSettingsView: View {
    @EnvironmentObject var model: AppModel
    let close: () -> Void
    @State private var c = Store.config
    @State private var routerMsg: String?
    @State private var routerTesting = false
    @State private var showTransfer = false
    @State private var confirmUnpair = false
    @State private var remoteMsg: String?
    @State private var remoteTesting = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker(L("Giao diện"), selection: $model.appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    TipTitle(title: L("Giao diện"), tip: L("Sáng, Tối, hoặc tự đổi theo macOS. Công tắc ☀️/🌙 ở góc dưới cũng đổi nhanh được."))
                }
                Section {
                    LabeledContent(L("Tên"), value: c.pcName)
                    TextField(L("Địa chỉ PC"), text: $c.host).autocorrectionDisabled()
                    TextField("Port", value: $c.port, format: .number.grouping(.never))
                    TextField("MAC (AA:BB:CC:DD:EE:FF)", text: $c.mac).autocorrectionDisabled()
                } header: {
                    TipTitle(title: "PC", tip: L("Địa chỉ PC là IP trong nhà của PC (vd 192.168.1.20), port 8765. MAC tự điền khi ghép nối. Muốn nhận cảnh báo tức thì trên điện thoại: dùng app ntfy."))
                }
                Section {
                    TextField(L("Địa chỉ broadcast"), text: $c.broadcast).autocorrectionDisabled()
                } header: {
                    TipTitle(title: L("Bật máy trong mạng nhà"), tip: L("Mac gửi broadcast; iPhone gửi thẳng tới IP của PC. Chỉ chạy khi đang ở cùng mạng với PC."))
                }
                Section {
                    TextField(L("Địa chỉ (IP công cộng / DDNS)"), text: $c.wakeHost).autocorrectionDisabled()
                    TextField(L("Port UDP bật máy"), value: $c.wakePort, format: .number.grouping(.never))
                    Toggle(L("Điều khiển qua internet"), isOn: $c.remoteControl)
                    if c.remoteControl {
                        TextField(L("Port TCP của PC"), value: $c.remotePort, format: .number.grouping(.never))
                    }
                    Button(remoteTesting ? L("Đang thử…") : L("Thử kết nối từ ngoài")) {
                        remoteTesting = true; remoteMsg = nil
                        let cfg = c
                        Task { remoteMsg = await PC.testRemote(cfg); remoteTesting = false }
                    }.disabled(remoteTesting || c.wakeHost.isEmpty)
                    if let remoteMsg { Text(remoteMsg).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    TipTitle(title: L("Ở ngoài nhà"), tip: L("Không cần router có SSH hay WireGuard. Bật máy từ xa: router mở port UDP 9 về PC. Điều khiển qua internet (trạng thái, Ngủ, Tắt): trên PC chạy \"BAT DIEU KHIEN TU XA.bat\" và router mở port TCP 8765 về PC. Địa chỉ: IP công cộng của nhà hoặc tên DDNS (nên dùng DDNS vì IP nhà hay đổi). Nên bấm Thử khi đang dùng 4G hoặc mạng ngoài."))
                }
                Section {
                    TextField(L("Địa chỉ router (để trống = \(c.routerHost.isEmpty ? "192.168.50.1" : c.routerHost))"), text: $c.sshHost).autocorrectionDisabled()
                    TextField("Port SSH", value: $c.sshPort, format: .number.grouping(.never))
                    TextField(L("Tên đăng nhập router"), text: $c.sshUser).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField(L("Mật khẩu router"), text: $c.sshPassword)
                    TextField(L("Lệnh bật máy"), text: $c.sshCommand).autocorrectionDisabled().font(.footnote.monospaced())
                    Button(routerTesting ? L("Đang thử…") : L("Thử đăng nhập router")) {
                        routerTesting = true; routerMsg = nil
                        let cfg = c
                        Task {
                            do { routerMsg = try await PC.testRouter(cfg) } catch { routerMsg = error.localText }
                            routerTesting = false
                        }
                    }.disabled(routerTesting)
                    if let routerMsg { Text(routerMsg).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    TipTitle(title: L("Nhờ router (SSH) · tuỳ chọn"), tip: L("Chỉ dùng khi router có SSH (vd ASUS: Quản trị → Hệ thống, tên và mật khẩu giống lúc đăng nhập trang router). Router không có SSH (vd VNPT iGate) thì để trống, dùng mục \"Ở ngoài nhà\"."))
                }
                WireGuardSection(conf: $c.wgConf, config: c)
                #if os(macOS)
                UpdateSection()
                Section {
                    HStack(spacing: 6) {
                        Button(L("Chuyển cài đặt sang iPhone…")) { showTransfer = true }
                        InfoTip(L("Hiện 1 mã QR: iPhone quét là xong hết (ghép nối, router, WireGuard), không phải nhập lại."))
                    }
                }
                #endif
                Section {
                    Button(L("Huỷ ghép nối"), role: .destructive) { confirmUnpair = true }
                        .confirmationDialog(L("Huỷ ghép nối với PC?"), isPresented: $confirmUnpair, titleVisibility: .visible) {
                            Button(L("Huỷ ghép nối"), role: .destructive) { model.unpair(); close() }
                            Button(L("Giữ nguyên"), role: .cancel) {}
                        } message: {
                            Text(L("Muốn ghép nối lại phải ở cùng mạng Wi-Fi với PC (ở nhà) và chạy MA GHEP NOI.bat trên PC. Ở ngoài không ghép lại được."))
                        }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            if c != model.config {
                HStack {
                    Button(L("Bỏ thay đổi")) { c = model.config }.glassButton()
                    Spacer()
                    Button(L("Lưu thay đổi")) { model.save(c); model.show(L("Đã lưu cài đặt ✓")) }.glassButton(prominent: true)
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: c != model.config)
        .onAppear { c = model.config }
        .sheet(isPresented: $showTransfer) { TransferQRSheet(config: c) }
    }
}


// MARK: - Cài đặt (mockup)

/// The Cài đặt screen inside the main window: a list of rows, some opening their own page.
struct SettingsScreen: View {
    @EnvironmentObject var model: AppModel
    let close: () -> Void
    @State private var page: Page = .root

    enum Page { case root, general, notifications, menubar }

    var body: some View {
        VStack(spacing: 10) {
            header.padding(.horizontal, 18)
            Group {
                switch page {
                case .root: ScrollView { root.padding(.horizontal, 18).padding(.bottom, 12) }
                case .general: GeneralSettingsView(close: close)
                case .notifications: ScrollView { NotificationSettings().padding(.horizontal, 18).padding(.bottom, 12) }
                case .menubar: ScrollView { MenuBarSettings().padding(.horizontal, 18).padding(.bottom, 12) }
                }
            }
            .transition(.opacity)
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: page)
    }

    private var title: String {
        switch page {
        case .root: L("Cài đặt")
        case .general: L("Cài đặt chung")
        case .notifications: L("Thông báo")
        case .menubar: "Menu Bar & Widget"
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { if page == .root { close() } else { page = .root } } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(BubbleButtonStyle())
            .foregroundStyle(.secondary)
            Image(systemName: page == .root ? "gearshape.fill" : "slider.horizontal.3")
                .font(.system(size: 20, weight: .semibold)).foregroundStyle(Brand.action)
            Text(title).font(.title3.weight(.semibold))
            Spacer()
        }
        .padding(.vertical, 10).padding(.horizontal, 10)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var root: some View {
        VStack(spacing: 10) {
            SettingRow(icon: "gearshape.fill", title: L("Cài đặt chung"),
                       subtitle: L("Kết nối PC, bật máy từ xa, giao diện, ghép nối")) { Chevron() }
                .rowButton { page = .general }
            SettingRow(icon: "bell.fill", title: L("Thông báo"), subtitle: L("Quản lý thông báo từ ứng dụng")) { Chevron() }
                .rowButton { page = .notifications }
            #if os(macOS)
            SettingRow(icon: "icloud.and.arrow.down.fill", title: L("Tự động cập nhật"), subtitle: L("Tự động cập nhật phiên bản mới (app + chương trình PC)")) {
                AutoUpdateToggle()
            }
            SettingRow(icon: "paperplane.fill", title: L("Khởi động cùng macOS"), subtitle: L("Mở Stark Smart khi khởi động máy")) {
                LaunchAtLoginSwitch()
            }
            SettingRow(icon: "square.grid.2x2.fill", title: "Menu Bar & Widget", subtitle: L("Tuỳ chỉnh tiện ích trên thanh menu")) { Chevron() }
                .rowButton { page = .menubar }
            #endif
            VStack(spacing: 0) {
                SettingRow(icon: "globe", title: L("Ngôn ngữ"), subtitle: nil, framed: false) {
                    Menu {
                        ForEach(Lang.allCases) { l in
                            Button { model.setLanguage(l) } label: {
                                if l == Lang.current { Label(l.name, systemImage: "checkmark") } else { Text(l.name) }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) { Text(Lang.current.name); Image(systemName: "chevron.right").font(.caption.weight(.bold)) }
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                Divider().opacity(0.5).padding(.horizontal, 14)
                VersionRows()
            }
            .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

private struct Chevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary) }
}

/// One row of the Cài đặt list: tinted icon, title + subtitle, trailing control.
struct SettingRow<Trailing: View>: View {
    let icon: String
    let title: String
    let subtitle: String?
    var framed = true
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let row = HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Brand.action)
                .frame(width: 34, height: 34)
                .background(Brand.action.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 6)
            trailing
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        if framed {
            row.glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            row
        }
    }
}

private extension View {
    /// Whole row tappable with the bubble feel.
    func rowButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { self }.buttonStyle(BubbleButtonStyle(cornerRadius: 20))
    }
}

/// Phiên bản ứng dụng + chương trình trên PC (with update buttons).
private struct VersionRows: View {
    @EnvironmentObject var model: AppModel
    #if os(macOS)
    @ObservedObject private var up = Updater.shared
    #endif
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "app.badge.checkmark").foregroundStyle(Brand.action).frame(width: 34)
                Text(L("Phiên bản ứng dụng")).font(.callout)
                Spacer()
                Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.callout.weight(.semibold))
                #if os(macOS)
                Button(up.busy ? "…" : (up.latest != nil ? L("Cập nhật") : L("Kiểm tra"))) {
                    Task { await up.check(install: up.latest != nil) }
                }
                .glassButton()
                .disabled(up.busy)
                #endif
            }
            #if os(macOS)
            if let st = up.status { Text(st).font(.caption).foregroundStyle(.secondary).padding(.leading, 46) }
            #endif
            HStack {
                Image(systemName: "desktopcomputer").foregroundStyle(Brand.action).frame(width: 34)
                Text(L("Chương trình trên PC")).font(.callout)
                Spacer()
                Text(model.status.map { "v\($0.version)" } ?? L("PC đang tắt")).font(.callout.weight(.semibold))
                Button(model.agentUpdating ? "…" : L("Cập nhật")) { Task { await model.updateAgentIfNeeded(force: true) } }
                    .glassButton()
                    .disabled(model.agentUpdating || model.status == nil)
            }
            if let m = model.agentUpdateMsg { Text(m).font(.caption).foregroundStyle(.secondary).padding(.leading, 46) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }
}

#if os(macOS)
private struct AutoUpdateToggle: View {
    @ObservedObject private var up = Updater.shared
    var body: some View {
        Toggle("", isOn: Binding(get: { up.auto }, set: { up.auto = $0 }))
            .labelsHidden().toggleStyle(.switch).tint(Brand.action)
    }
}

private struct LaunchAtLoginSwitch: View {
    @EnvironmentObject var model: AppModel
    @State private var on = SMAppService.mainApp.status == .enabled
    var body: some View {
        Toggle("", isOn: Binding(get: { on }, set: { v in
            do {
                if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                model.show(L("Không đặt được. Vào Cài đặt hệ thống → Cài đặt chung → Mục đăng nhập để thêm Stark Smart."))
            }
            on = SMAppService.mainApp.status == .enabled
        }))
        .labelsHidden().toggleStyle(.switch).tint(Brand.action)
    }
}

/// Menu Bar & Widget page.
private struct MenuBarSettings: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 10) {
            SettingRow(icon: "menubar.rectangle", title: L("Biểu tượng trên thanh menu"),
                       subtitle: L("Xem trạng thái PC, Bật / Ngủ / Tắt nhanh mà không cần mở cửa sổ")) {
                Toggle("", isOn: $model.showMenuBar).labelsHidden().toggleStyle(.switch).tint(Brand.action)
            }
            SettingRow(icon: "pin.fill", title: L("Ghim cửa sổ"), subtitle: L("Cửa sổ Stark Smart luôn nằm trên các cửa sổ khác")) {
                Toggle("", isOn: $model.pinned).labelsHidden().toggleStyle(.switch).tint(Brand.action)
            }
            SettingRow(icon: "square.grid.2x2.fill", title: "Widget",
                       subtitle: L("Chuột phải màn hình nền → Sửa tiện ích → tìm Stark Smart. Widget hiện trạng thái PC và bật máy một chạm.")) { EmptyView() }
        }
    }
}
#else
private struct MenuBarSettings: View { var body: some View { EmptyView() } }
#endif

/// Thông báo page: permission + one switch per kind.
private struct NotificationSettings: View {
    @State private var allowed = true
    @State private var values: [Notifier.Kind: Bool] = [:]
    var body: some View {
        VStack(spacing: 10) {
            if !allowed {
                SettingRow(icon: "bell.badge.fill", title: L("Chưa cho phép thông báo"),
                           subtitle: L("Bấm Cho phép, hoặc vào Cài đặt hệ thống → Thông báo → Stark Smart")) {
                    Button(L("Cho phép")) { Task { allowed = await Notifier.requestPermission() } }.glassButton(prominent: true)
                }
            }
            ForEach(Notifier.Kind.allCases, id: \.self) { k in
                SettingRow(icon: k.icon, title: k.title, subtitle: k.detail) {
                    Toggle("", isOn: Binding(get: { values[k] ?? Notifier.isOn(k) }, set: { v in
                        values[k] = v
                        Notifier.set(k, v)
                        if v { Task { allowed = await Notifier.requestPermission() } }
                    }))
                    .labelsHidden().toggleStyle(.switch).tint(Brand.action)
                }
            }
        }
        .task { allowed = await Notifier.allowed() }
    }
}
