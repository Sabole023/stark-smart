import SwiftUI

struct PairView: View {
    @EnvironmentObject var model: AppModel
    @State private var host = ""
    @State private var pin = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Card {
            Label("Ghép nối với PC", systemImage: "link").font(.headline)
            Text("Trên PC, chạy \"MA GHEP NOI.bat\" để lấy mã 6 số. Lần đầu nên làm khi điện thoại/Mac đang ở mạng nhà.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Địa chỉ PC (vd 192.168.50.31)", text: $host)
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            TextField("Mã ghép nối", text: $pin)
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
            Button {
                working = true; error = nil
                model.pair(host: host, pin: pin) { err in
                    Task { @MainActor in working = false; error = err; if err == nil { model.show("Đã ghép nối ✓") } }
                }
            } label: {
                HStack { if working { ProgressView() }; Text("Ghép nối") }.frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(working || host.isEmpty || pin.count < 4)
        }
        .onAppear { if host.isEmpty { host = model.config.host } }
    }
}
