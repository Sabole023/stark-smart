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
                    if c.wakeMethod == .lanBroadcast {
                        TextField("Địa chỉ broadcast", text: $c.broadcast).autocorrectionDisabled()
                    } else {
                        TextField("Địa chỉ (IP công cộng / DDNS)", text: $c.wakeHost).autocorrectionDisabled()
                        TextField("Port UDP", value: $c.wakePort, format: .number)
                    }
                } header: {
                    Text("Bật máy (Wake-on-LAN)")
                } footer: {
                    Text("Mac trong mạng nhà: dùng broadcast. iPhone hoặc ở ngoài: dùng địa chỉ + port đã mở trên router, trỏ tới PC.")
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
