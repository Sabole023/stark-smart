import SwiftUI
#if os(iOS)
import VisionKit
#endif

struct PairView: View {
    @EnvironmentObject var model: AppModel
    @State private var host = ""
    @State private var pin = ""
    @State private var working = false
    @State private var error: String?
    @State private var scanning = false

    var body: some View {
        Card {
            #if os(iOS)
            if DataScannerViewController.isSupported {
                Button {
                    scanning = true
                } label: {
                    Label("Quét mã từ Mac (nhanh nhất)", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Text("Trên Mac: Stark Smart → Cài đặt → \"Chuyển cài đặt sang iPhone\". Hoặc ghép nối tay bên dưới.")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
            }
            #endif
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
        #if os(iOS)
        .sheet(isPresented: $scanning) {
            QRScanner(accept: { $0.hasPrefix(Transfer.prefix) }) { text in
                scanning = false
                if var c = Transfer.decode(text) {
                    if c.wakeMethod == .lanBroadcast { c.wakeMethod = .routerSSH } // iPhone can't broadcast
                    model.save(c)
                    model.show("Đã nhận cài đặt từ Mac ✓")
                } else {
                    error = "Mã không hợp lệ"
                }
            }
            .ignoresSafeArea()
        }
        #endif
    }
}
