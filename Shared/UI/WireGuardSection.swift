import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import VisionKit
#endif

/// Settings block for the in-app WireGuard tunnel: import (file / paste / QR), test, remove.
struct WireGuardSection: View {
    @Binding var conf: String
    let config: Config
    @State private var importing = false
    @State private var scanning = false
    @State private var message: String?
    @State private var testing = false

    var body: some View {
        Section {
            if let d = Net.describe(conf) {
                LabeledContent("Đã có cấu hình", value: d).font(.footnote)
                Button(testing ? "Đang thử…" : "Thử kết nối qua WireGuard") { test() }.disabled(testing)
                Button("Xoá cấu hình", role: .destructive) { conf = ""; Net.closeTunnel(); message = nil }
            } else {
                Button("Nhập file .conf…") { importing = true }
                #if os(iOS)
                if DataScannerViewController.isSupported {
                    Button("Quét mã QR trên trang router") { scanning = true }
                }
                #endif
                Button("Dán từ bộ nhớ tạm") { use(clipboard()) }
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("Bật từ mọi nơi (WireGuard trong app)")
        } footer: {
            Text("Bấm Bật PC ở đâu cũng được (4G/5G, Wi-Fi khác): app tự mở đường hầm WireGuard riêng về router rồi tắt, không bật VPN của máy. Lấy cấu hình ở router ASUS: VPN → VPN Server → WireGuard → client. Nhớ lưu.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .plainText, .item]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            use((try? String(contentsOf: url, encoding: .utf8)) ?? "")
        }
        #if os(iOS)
        .sheet(isPresented: $scanning) {
            QRScanner(accept: { $0.contains("PrivateKey") }) { text in scanning = false; use(text) }
                .ignoresSafeArea()
        }
        #endif
    }

    private func use(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Net.describe(t) != nil {
            conf = t
            message = "Đã nhập. Bấm Lưu, rồi thử kết nối (nên thử khi đang dùng 4G)."
        } else {
            message = "Không phải cấu hình WireGuard (cần có [Interface] PrivateKey và Endpoint)."
        }
    }

    private func clipboard() -> String {
        #if os(iOS)
        return UIPasteboard.general.string ?? ""
        #else
        return NSPasteboard.general.string(forType: .string) ?? ""
        #endif
    }

    private func test() {
        testing = true
        message = nil
        var c = config
        c.wgConf = conf
        Task {
            do { message = try await PC.testTunnel(c) }
            catch { message = error.localizedDescription }
            testing = false
        }
    }
}

#if os(iOS)
/// Camera QR reader (VisionKit). Calls back once with the first QR text it sees.
struct QRScanner: UIViewControllerRepresentable {
    var accept: (String) -> Bool = { _ in true }
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                           qualityLevel: .accurate, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(accept: accept, found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let accept: (String) -> Bool
        let found: (String) -> Void
        var done = false
        init(accept: @escaping (String) -> Bool, found: @escaping (String) -> Void) { self.accept = accept; self.found = found }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in addedItems {
                if case .barcode(let b) = item, let text = b.payloadStringValue, accept(text) {
                    done = true
                    dataScanner.stopScanning()
                    found(text)
                    return
                }
            }
        }
    }
}
#endif
