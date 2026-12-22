import SwiftUI
import CoreImage.CIFilterBuiltins

/// A QR code picture for a piece of text.
struct QRImage: View {
    let text: String

    var body: some View {
        if let img = Self.make(text) {
            Image(decorative: img, scale: 1).interpolation(.none).resizable().scaledToFit()
        } else {
            Text(L("Không tạo được mã QR"))
        }
    }

    static func make(_ text: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }
}

/// Settings → "Chuyển sang iPhone": shows every setting as one QR for the other device to scan.
struct TransferQRSheet: View {
    let config: Config
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Text(L("Chuyển cài đặt sang iPhone")).font(.title3.bold())
            Text(L("Trên iPhone: mở Stark Smart → \"Quét mã từ Mac\" và hướng camera vào mã này."))
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let code = Transfer.encode(config) {
                QRImage(text: code)
                    .frame(width: 320, height: 320)
                    .padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
            }
            Text(L("⚠️ Mã này chứa mật khẩu router và khoá kết nối. Đóng ngay khi quét xong, đừng chụp lại."))
                .font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            Button(L("Xong")) { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(minWidth: 420)
    }
}
