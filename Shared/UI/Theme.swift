import SwiftUI

enum Theme {
    static let on = Color(red: 0.13, green: 0.77, blue: 0.37)
    static let starting = Color(red: 0.96, green: 0.62, blue: 0.04)
    static let off = Color(red: 0.39, green: 0.45, blue: 0.55)
    static let accent = Color("AccentColor")
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.primary.opacity(0.06)))
    }
}

func fmtDuration(_ sec: Int64) -> String {
    let h = sec / 3600, m = sec % 3600 / 60
    return h > 0 ? "\(h) giờ \(m) phút" : "\(m) phút"
}
