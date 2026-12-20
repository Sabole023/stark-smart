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
                    TextField("Địa chỉ broadcast", text: $c.broadcast).autocorrectionDisabled()
                } header: {
                    Text("Bật máy trong mạng nhà")
                } footer: {
                    Text("Mac gửi broadcast; iPhone gửi thẳng tới IP của PC. Chỉ chạy khi đang ở cùng mạng với PC.")
                }
                Section {
                    TextField("Địa chỉ router (vd 192.168.50.1)", text: $c.sshHost).autocorrectionDisabled()
                    TextField("Port SSH", value: $c.sshPort, format: .number)
                    TextField("Tên đăng nhập router", text: $c.sshUser).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Mật khẩu router", text: $c.sshPassword)
                    TextField("Lệnh bật máy", text: $c.sshCommand).autocorrectionDisabled().font(.footnote.monospaced())
                } header: {
                    Text("Nhờ router (SSH) · chắc chắn nhất")
                } footer: {
                    Text("Router ASUS: bật SSH ở Quản trị → Hệ thống (chỉ trong mạng nội bộ). Ở ngoài nhà (4G/5G, Wi-Fi khác): bật app WireGuard về nhà rồi bấm Bật PC.")
                }
                Section {
                    TextField("Địa chỉ (IP công cộng / DDNS)", text: $c.wakeHost).autocorrectionDisabled()
                    TextField("Port UDP", value: $c.wakePort, format: .number)
                } header: {
                    Text("Địa chỉ + port (tuỳ chọn)")
                } footer: {
                    Text("Chỉ dùng khi router mở sẵn một port UDP trỏ tới PC. Để trống nếu không có.")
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
