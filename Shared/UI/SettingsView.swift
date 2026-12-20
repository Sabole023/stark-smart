import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var c = Store.config

    var body: some View {
        NavigationStack {
            Form {
                Section("PC") {
                    LabeledContent("Tên", value: c.pcName)
                    TextField("Địa chỉ PC", text: $c.host).autocorrectionDisabled()
                    TextField("Port", value: $c.port, format: .number)
                    TextField("MAC (AA:BB:CC:DD:EE:FF)", text: $c.mac).autocorrectionDisabled()
                }
                Section {
                    Picker("Cách gửi", selection: $c.wakeMethod) {
                        ForEach(WakeMethod.allCases) { Text($0.title).tag($0) }
                    }
                    switch c.wakeMethod {
                    case .lanBroadcast:
                        TextField("Địa chỉ broadcast", text: $c.broadcast).autocorrectionDisabled()
                    case .udpHost:
                        TextField("Địa chỉ (IP công cộng / DDNS)", text: $c.wakeHost).autocorrectionDisabled()
                        TextField("Port UDP", value: $c.wakePort, format: .number)
                    case .routerSSH:
                        TextField("Địa chỉ router (vd 192.168.50.1)", text: $c.sshHost).autocorrectionDisabled()
                        TextField("Port SSH", value: $c.sshPort, format: .number)
                        TextField("Tên đăng nhập router", text: $c.sshUser).autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                        SecureField("Mật khẩu router", text: $c.sshPassword)
                        TextField("Lệnh bật máy", text: $c.sshCommand).autocorrectionDisabled().font(.footnote.monospaced())
                    }
                } header: {
                    Text("Bật máy (Wake-on-LAN)")
                } footer: {
                    Text("Mac trong mạng nhà: broadcast. iPhone: \"Nhờ router (SSH)\" (router ASUS: bật SSH trong mạng nội bộ ở Quản trị → Hệ thống). Ở ngoài nhà: bật app WireGuard về nhà rồi dùng cách này, hoặc dùng địa chỉ + port đã mở trên router.")
                }
                Section {
                    Button("Huỷ ghép nối", role: .destructive) { model.unpair(); dismiss() }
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
        .frame(minWidth: 380, minHeight: 460)
    }
}
