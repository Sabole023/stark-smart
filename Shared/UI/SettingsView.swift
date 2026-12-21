import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var c = Store.config
    @State private var routerMsg: String?
    @State private var routerTesting = false
    @State private var showTransfer = false
    @State private var confirmUnpair = false
    @State private var remoteMsg: String?
    @State private var remoteTesting = false

    var body: some View {
        NavigationStack {
            Form {
                ThemeSection()
                Section("PC") {
                    LabeledContent("Tên", value: c.pcName)
                    TextField("Địa chỉ PC", text: $c.host).autocorrectionDisabled()
                    TextField("Port", value: $c.port, format: .number)
                    TextField("MAC (AA:BB:CC:DD:EE:FF)", text: $c.mac).autocorrectionDisabled()
                }
                Section {
                    TextField("Địa chỉ broadcast", text: $c.broadcast).autocorrectionDisabled()
                } header: {
                    Text("Bật máy trong mạng nhà")
                } footer: {
                    Text("Mac gửi broadcast; iPhone gửi thẳng tới IP của PC. Chỉ chạy khi đang ở cùng mạng với PC.")
                }
                Section {
                    TextField("Địa chỉ (IP công cộng / DDNS)", text: $c.wakeHost).autocorrectionDisabled()
                    TextField("Port UDP bật máy", value: $c.wakePort, format: .number)
                    Toggle("Điều khiển qua internet", isOn: $c.remoteControl)
                    if c.remoteControl {
                        TextField("Port TCP của PC", value: $c.remotePort, format: .number)
                    }
                    Button(remoteTesting ? "Đang thử…" : "Thử kết nối từ ngoài") {
                        remoteTesting = true; remoteMsg = nil
                        let cfg = c
                        Task { remoteMsg = await PC.testRemote(cfg); remoteTesting = false }
                    }.disabled(remoteTesting || c.wakeHost.isEmpty)
                    if let remoteMsg { Text(remoteMsg).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Ở ngoài nhà · router mở port (không cần SSH / WireGuard)")
                } footer: {
                    Text("Bật máy từ xa: router mở port UDP (thường là 9) về PC. Điều khiển qua internet (xem trạng thái, Ngủ, Tắt): trên PC chạy \"BAT DIEU KHIEN TU XA.bat\" và router mở port TCP 8765 về PC. Nên dùng tên DDNS vì IP nhà hay đổi. Nên bấm Thử khi đang dùng 4G hoặc mạng ngoài.")
                }
                Section {
                    TextField("Địa chỉ router (để trống = \(c.routerHost.isEmpty ? "192.168.50.1" : c.routerHost))", text: $c.sshHost).autocorrectionDisabled()
                    TextField("Port SSH", value: $c.sshPort, format: .number)
                    TextField("Tên đăng nhập router", text: $c.sshUser).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Mật khẩu router", text: $c.sshPassword)
                    TextField("Lệnh bật máy", text: $c.sshCommand).autocorrectionDisabled().font(.footnote.monospaced())
                    Button(routerTesting ? "Đang thử…" : "Thử đăng nhập router") {
                        routerTesting = true; routerMsg = nil
                        let cfg = c
                        Task {
                            do { routerMsg = try await PC.testRouter(cfg) } catch { routerMsg = error.localizedDescription }
                            routerTesting = false
                        }
                    }.disabled(routerTesting)
                    if let routerMsg { Text(routerMsg).font(.footnote).foregroundStyle(.secondary) }
                } header: {
                    Text("Nhờ router (SSH) · chỉ khi router có SSH, không thì để trống")
                } footer: {
                    Text(c.routerReady ? "Router ASUS: SSH bật ở Quản trị → Hệ thống (chỉ trong mạng nội bộ). Tên và mật khẩu giống lúc đăng nhập trang router."
                                       : (c.wakeHost.isEmpty ? "Không bắt buộc. Router không có SSH (vd VNPT iGate) thì dùng mục \"Ở ngoài nhà\" phía trên."
                                                             : "Không cần: đã dùng Địa chỉ + port phía trên để bật máy từ ngoài."))
                }
                WireGuardSection(conf: $c.wgConf, config: c)
                #if os(macOS)
                UpdateSection()
                Section {
                    Button("Chuyển cài đặt sang iPhone…") { showTransfer = true }
                } footer: {
                    Text("Hiện 1 mã QR: iPhone quét là xong hết (ghép nối, router, WireGuard), không phải nhập lại.")
                }
                #endif
                Section {
                    Button("Huỷ ghép nối", role: .destructive) { confirmUnpair = true }
                        .confirmationDialog("Huỷ ghép nối với PC?", isPresented: $confirmUnpair, titleVisibility: .visible) {
                            Button("Huỷ ghép nối", role: .destructive) { model.unpair(); dismiss() }
                            Button("Giữ nguyên", role: .cancel) {}
                        } message: {
                            Text("Muốn ghép nối lại phải ở cùng mạng Wi-Fi với PC (ở nhà) và chạy MA GHEP NOI.bat trên PC. Ở ngoài không ghép lại được.")
                        }
                } footer: {
                    Text("Stark Smart \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") · cảnh báo tức thì: dùng app ntfy")
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Cài đặt")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Lưu") { model.save(c); dismiss() } }
            }
        }
        .frame(minWidth: 460, minHeight: 560)
        .sheet(isPresented: $showTransfer) { TransferQRSheet(config: c) }
    }
}
